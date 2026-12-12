import XCTest
import SonaCore
@testable import Sona

/// Exercise the real pipe and cancellation code with local utilities, never a paid provider.
final class BuildProcessTests: XCTestCase {
    private let echo = URL(fileURLWithPath: "/bin/cat")
    private let slow = URL(fileURLWithPath: "/bin/sleep")

    func testLargeBidirectionalInputAndNoCredentialsInEnvironment() async throws {
        let bytes = Data(String(repeating: "Río 🌙\n", count: 50_000).utf8)
        let reply = try await BuildProcess.invoke(echo, arguments: [], input: bytes, timeout: 5)
        XCTAssertEqual(reply.output, bytes)
        XCTAssertTrue(reply.diagnostics.isEmpty)
        XCTAssertEqual(reply.status, 0)
        XCTAssertEqual(BuildProcess.environment["GROK_CURSOR_MCPS_ENABLED"], "0")
        XCTAssertFalse(BuildProcess.environment.keys.contains { $0.contains("KEY") || $0.contains("TOKEN") })
    }

    func testEarlyExitWhileWritingAndNonzeroStatus() async throws {
        let result = try await BuildProcess.invoke(echo, arguments: ["no-such-file"],
                                                   input: Data(repeating: 65, count: 500_000), timeout: 4)
        XCTAssertNotEqual(result.status, 0)
        XCTAssertFalse(result.diagnostics.isEmpty)
        XCTAssertTrue(result.output.isEmpty)
    }

    func testIncompleteInputIsNotSuccessEvenWithZeroExitStatus() async throws {
        do {
            _ = try await BuildProcess.invoke(URL(fileURLWithPath: "/usr/bin/true"), arguments: [],
                                              input: Data(repeating: 65, count: 500_000), timeout: 4)
            XCTFail("Process never read the input")
        } catch BuildFailure.unavailable {}
    }

    func testRejectOutputOverTheLimit() async throws {
        do {
            _ = try await BuildProcess.invoke(echo, arguments: [],
                                              input: Data(repeating: 1, count: BuildRequest.outputLimit + 1), timeout: 4)
            XCTFail("Oversized reply was accepted")
        } catch ModelTask.Failure.response {}
    }

    func testTimeoutEndsUnresponsiveCommand() async throws {
        let start = Date()
        do {
            _ = try await BuildProcess.invoke(slow, arguments: ["10"], input: Data("input".utf8), timeout: 0.1)
            XCTFail("Expected timeout")
        } catch BuildFailure.timeout {}
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }

    func testCancellationBeforeAndDuringLaunch() async throws {
        for delay: UInt64 in [0, 100_000_000] {
            let task = Task {
                try await BuildProcess.invoke(slow, arguments: ["10"], input: Data("input".utf8), timeout: 5)
            }
            if delay > 0 { try await Task.sleep(nanoseconds: delay) }
            task.cancel()
            do {
                _ = try await task.value
                XCTFail("Expected cancellation")
            } catch is CancellationError {}
        }
    }
}
