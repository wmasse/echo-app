import Foundation
import Network

/// A tiny one-shot web server on 127.0.0.1 that catches Spotify's sign-in redirect.
///
/// Spotify only allows `https://` redirects or loopback IP literals (`http://127.0.0.1:PORT`),
/// so a desktop app listens locally, opens the browser, and waits for `/callback?code=…`.
final class LoopbackServer: @unchecked Sendable {
    enum ServerError: LocalizedError {
        case timedOut, cancelled, couldNotStart(String)

        var errorDescription: String? {
            switch self {
            case .timedOut: "Sign-in timed out. Try connecting again."
            case .cancelled: "Sign-in was cancelled."
            case .couldNotStart(let why): "Couldn't listen for Spotify's sign-in response (\(why)). Is another copy of Spotifriend running?"
            }
        }
    }

    private let port: UInt16
    private let queue = DispatchQueue(label: "app.spotifriend.loopback")
    // Everything below is only touched on `queue`.
    private var listener: NWListener?
    private var continuation: CheckedContinuation<URL, Error>?
    private var finished = false

    init(port: UInt16) { self.port = port }

    /// Starts listening, calls `onReady` once the port is open, and returns the first `/callback` URL.
    func waitForCallback(timeout: TimeInterval, onReady: @escaping @Sendable () -> Void) async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
                queue.async { self.start(cont, timeout: timeout, onReady: onReady) }
            }
        } onCancel: {
            self.cancel()
        }
    }

    func cancel() {
        queue.async { self.finish(.failure(ServerError.cancelled)) }
    }

    private func start(_ cont: CheckedContinuation<URL, Error>, timeout: TimeInterval, onReady: @escaping @Sendable () -> Void) {
        if finished {
            cont.resume(throwing: ServerError.cancelled)
            return
        }
        continuation = cont
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            params.requiredInterfaceType = .loopback
            let listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: port)!)
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready: onReady()
                case .failed(let error): self?.finish(.failure(ServerError.couldNotStart(error.localizedDescription)))
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in self?.handle(connection) }
            listener.start(queue: queue)
            self.listener = listener
            queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                self?.finish(.failure(ServerError.timedOut))
            }
        } catch {
            finish(.failure(ServerError.couldNotStart(error.localizedDescription)))
        }
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 32 * 1024) { [weak self] data, _, _, _ in
            guard let self else { connection.cancel(); return }
            let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let requestLine = request.components(separatedBy: "\r\n").first ?? ""
            let parts = requestLine.split(separator: " ")
            guard parts.count >= 2, parts[0] == "GET",
                  let url = URL(string: "http://127.0.0.1:\(self.port)\(parts[1])"),
                  url.path == "/callback"
            else {
                self.respond(connection, status: "404 Not Found", body: "Not found")
                return
            }
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let succeeded = items.contains { $0.name == "code" }
            self.respond(connection, status: "200 OK", body: Self.page(succeeded: succeeded))
            self.finish(.success(url))
        }
    }

    private func respond(_ connection: NWConnection, status: String, body: String) {
        let bodyData = Data(body.utf8)
        let header = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(header.utf8) + bodyData, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func finish(_ result: Result<URL, Error>) {
        guard !finished else { return }
        finished = true
        let cont = continuation
        continuation = nil
        // Leave the port open a moment so the browser gets its "you're connected" page.
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.listener?.cancel()
            self?.listener = nil
        }
        cont?.resume(with: result)
    }

    private static func page(succeeded: Bool) -> String {
        let title = succeeded ? "You're connected 🎧" : "Sign-in didn't go through"
        let message = succeeded
            ? "Spotifriend is linked to your Spotify. You can close this tab and head back to the app."
            : "Spotify didn't grant access. Close this tab and try connecting again from Spotifriend."
        return """
        <!doctype html><html><head><meta charset="utf-8"><title>Spotifriend</title>
        <style>
          :root { color-scheme: light dark; }
          body { font: 16px -apple-system, BlinkMacSystemFont, sans-serif; display: grid; place-items: center;
                 min-height: 100vh; margin: 0; background: Canvas; color: CanvasText; }
          .card { text-align: center; max-width: 420px; padding: 40px; }
          .badge { width: 72px; height: 72px; border-radius: 18px; margin: 0 auto 20px;
                   background: linear-gradient(135deg, #22d66b, #0b8c8c); }
          h1 { font-size: 24px; margin: 0 0 8px; }
          p { opacity: .7; line-height: 1.5; }
        </style></head>
        <body><div class="card"><div class="badge"></div><h1>\(title)</h1><p>\(message)</p></div></body></html>
        """
    }
}
