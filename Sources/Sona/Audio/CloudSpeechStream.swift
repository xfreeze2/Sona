import Foundation
import SonaCore

@MainActor
final class CloudSpeechStream: SpeechStream {
    private let session: URLSession
    private let socket: URLSessionWebSocketTask
    private var handler: SpeechHandler?
    private var outbox = AudioOutbox()
    private var listener: Task<Void, Never>?
    private var writer: Task<Void, Never>?
    private var handshake: Task<Void, Never>?

    init(key: String, diarize: Bool, handler: @escaping SpeechHandler) {
        let endpoint = "wss://api.x.ai/v1/stt?sample_rate=16000&encoding=pcm&interim_results=true"
        let url = URL(string: endpoint + (diarize ? "&diarize=true" : ""))!
        var request = URLRequest(url: url)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        session = URLSession(configuration: config)
        socket = session.webSocketTask(with: request)
        self.handler = handler
        socket.resume()
        handshake = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 8_000_000_000) } catch { return }
            if self?.outbox.ready == false { self?.handler?(.failure(.timeout)) }
        }
        listener = Task { [weak self, socket] in
            let decoder = JSONDecoder()
            do {
                while !Task.isCancelled {
                    let message = try await socket.receive()
                    guard let self, !Task.isCancelled else { return }
                    let data: Data
                    switch message {
                    case .string(let string): data = Data(string.utf8)
                    case .data(let bytes): data = bytes
                    @unknown default: continue
                    }
                    let event = try decoder.decode(AudioEvent.self, from: data)
                    switch event {
                    case .created:
                        handshake?.cancel()
                        outbox.created()
                        drain()
                    case .partial, .done: self.handler?(.success(event))
                    case .failure: self.handler?(.failure(.connection)); return
                    case .ignored: break
                    }
                }
            } catch {
                if !Task.isCancelled { self?.handler?(.failure(.connection)) }
            }
        }
    }

    func append(_ frame: AudioFrame) {
        guard handler != nil, !outbox.finishing else { return }
        guard outbox.append(frame.pcm) else { handler?(.failure(.timeout)); return }
        drain()
    }

    func finish() {
        outbox.finish()
        drain()
    }

    private func drain() {
        guard outbox.ready, writer == nil, handler != nil else { return }
        writer = Task { [weak self, socket] in
            do {
                while !Task.isCancelled, let message = self?.outbox.next() {
                    switch message {
                    case .binary(let data): try await socket.send(.data(data))
                    case .text(let text): try await socket.send(.string(text))
                    }
                }
                self?.writer = nil
            } catch {
                if !Task.isCancelled { self?.handler?(.failure(.connection)) }
            }
        }
    }

    func cancel() {
        handler = nil
        handshake?.cancel()
        writer?.cancel()
        listener?.cancel()
        outbox = AudioOutbox()
        socket.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
    }
}
