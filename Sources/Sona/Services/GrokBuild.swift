import Foundation
import SonaCore

enum GrokBuild {
    static var executable: URL? {
        let files = FileManager.default
        return [
            files.homeDirectoryForCurrentUser.appendingPathComponent(".grok/bin/grok"),
            URL(fileURLWithPath: "/opt/homebrew/bin/grok"),
            URL(fileURLWithPath: "/usr/local/bin/grok")
        ].first { files.isExecutableFile(atPath: $0.path) }
    }

    static func run(_ task: ModelTask, text: String) async throws -> ModelTask.Output {
        try Task.checkCancellation()
        guard let executable else { throw BuildFailure.missing }
        let request = try BuildRequest(task, text: text)
        let result = try await BuildProcess.invoke(executable, arguments: request.arguments,
                                                   input: request.input, timeout: request.timeout)
        try Task.checkCancellation()
        return try request.parse(stdout: result.output, stderr: result.diagnostics, status: result.status)
    }

    static func check() async throws {
        _ = try await run(.proofread, text: "the plans is ready.")
    }
}

/// A one-shot subprocess. Its queue serializes exit, pipe completion, timeout
/// and cancellation. Drain both outputs while writing, even for long call notes.
final class BuildProcess: @unchecked Sendable {
    struct Reply {
        var output = Data()
        var diagnostics = Data()
        var status: Int32 = -1
    }

    private let queue = DispatchQueue(label: "app.sona.voice.build", qos: .userInitiated)
    private let process = Process()
    private var channels: [DispatchIO] = []
    private var completion: CheckedContinuation<Reply, Error>?
    private var cancelled = false
    private var incompleteInput = false
    private var pending = 4 // stdin, stdout, stderr, exit
    private var reply = Reply()

    private init() {}

    static var environment: [String: String] {
        // Never inherit shell API keys, provider overrides or other app secrets.
        let files = FileManager.default
        var values = [
            "HOME": files.homeDirectoryForCurrentUser.path, "TMPDIR": files.temporaryDirectory.path,
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8",
            "GROK_WRITE_FILE": "0", "GROK_WEB_FETCH": "0", "GROK_PROMPT_SUGGESTIONS": "0"
        ]
        for source in ["CURSOR", "CLAUDE"] {
            for feature in ["AGENTS", "SKILLS", "RULES", "MCPS", "HOOKS"] {
                values["GROK_\(source)_\(feature)_ENABLED"] = "0"
            }
        }
        return values
    }

    static func invoke(_ executable: URL, arguments: [String], input: Data, timeout: TimeInterval) async throws -> Reply {
        try Task.checkCancellation()
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent("Sona-\(UUID())", isDirectory: true)
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch { throw BuildFailure.unavailable }
        defer { try? files.removeItem(at: directory) }
        let job = BuildProcess()
        job.process.executableURL = executable
        job.process.arguments = arguments
        job.process.currentDirectoryURL = directory
        job.process.environment = environment
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                job.queue.async { job.start(input, timeout: timeout, continuation: continuation) }
            }
        } onCancel: {
            job.queue.async {
                job.cancelled = true
                job.finish(.failure(CancellationError()))
            }
        }
    }

    private func start(_ input: Data, timeout: TimeInterval, continuation: CheckedContinuation<Reply, Error>) {
        guard !cancelled else { continuation.resume(throwing: CancellationError()); return }
        completion = continuation
        let source = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = source
        process.standardOutput = output
        process.standardError = errors
        process.terminationHandler = { [weak self] child in
            self?.queue.async { [weak self] in
                self?.reply.status = child.terminationStatus
                self?.completedPart()
            }
        }
        // An older CLI may exit before reading stdin. Don't let SIGPIPE terminate Sona.
        let handle = source.fileHandleForWriting
        guard fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
            finish(.failure(BuildFailure.unavailable)); return
        }
        do { try process.run() } catch { finish(.failure(BuildFailure.unavailable)); return }
        queue.asyncAfter(deadline: .now() + timeout) { [weak self] in self?.finish(.failure(BuildFailure.timeout)) }
        read(output, into: \.output, limit: BuildRequest.outputLimit)
        read(errors, into: \.diagnostics, limit: 32_768)
        let writer = channel(handle)
        let bytes = input.withUnsafeBytes { DispatchData(bytes: $0) }
        writer.write(offset: 0, data: bytes, queue: queue) { [weak self] done, remainder, error in
            if done {
                writer.close()
                self?.incompleteInput = error != 0 || (remainder?.count ?? 0) != 0
                self?.completedPart()
            }
        }
    }

    private func channel(_ handle: FileHandle) -> DispatchIO {
        let stream = DispatchIO(type: .stream, fileDescriptor: handle.fileDescriptor, queue: queue) { _ in
            try? handle.close()
        }
        channels.append(stream)
        return stream
    }

    private func read(_ pipe: Pipe, into key: WritableKeyPath<Reply, Data>, limit: Int) {
        let reader = channel(pipe.fileHandleForReading)
        reader.read(offset: 0, length: limit + 1, queue: queue) { [weak self] done, bytes, error in
            guard let self, completion != nil else { return }
            if let bytes { reply[keyPath: key].append(Data(bytes)) }
            guard error == 0, reply[keyPath: key].count <= limit else {
                finish(.failure(ModelTask.Failure.response)); return
            }
            if done { completedPart() }
        }
    }

    private func completedPart() {
        pending -= 1
        guard pending == 0 else { return }
        if incompleteInput && reply.status == 0 { finish(.failure(BuildFailure.unavailable)) }
        else { finish(.success(reply)) }
    }

    private func finish(_ result: Result<Reply, Error>) {
        guard let completion else { return }
        self.completion = nil
        channels.forEach { $0.close(flags: .stop) }
        if process.isRunning {
            process.terminate()
            queue.asyncAfter(deadline: .now() + 1) { [process] in
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }
        completion.resume(with: result)
    }
}
