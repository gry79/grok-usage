#if canImport(AppKit)
import Foundation
import GrokUsageCore
import Network

enum LoopbackOAuthError: Error {
    case bindFailed
    case timedOut
    case accessDenied
    case missingCode
}

struct OAuthCallback: Equatable {
    var code: String
    var state: String
}

/// Listens on the registered loopback redirect (`127.0.0.1:56121/callback` by default).
/// The port comes from `OAuthEndpoints` so there is one place to change it.
enum LoopbackOAuthServer {
    static func waitForCallback(timeout: TimeInterval = 180) async throws -> OAuthCallback {
        try await withThrowingTaskGroup(of: OAuthCallback.self) { group in
            group.addTask {
                try await listen()
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                throw LoopbackOAuthError.timedOut
            }
            guard let callback = try await group.next() else {
                throw LoopbackOAuthError.bindFailed
            }
            group.cancelAll()
            return callback
        }
    }

    private static func listen() async throws -> OAuthCallback {
        let port = UInt16(OAuthEndpoints.redirectPort)
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw LoopbackOAuthError.bindFailed
        }
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredInterfaceType = .loopback
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters, on: nwPort)
        } catch {
            throw LoopbackOAuthError.bindFailed
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let box = ResumeBox(continuation)
                let bridge = ConnectionBridge(box: box, listener: listener)
                listener.stateUpdateHandler = { state in
                    switch state {
                    case .failed:
                        box.resume(throwing: LoopbackOAuthError.bindFailed)
                    case .cancelled:
                        box.resume(throwing: CancellationError())
                    default:
                        break
                    }
                }
                listener.newConnectionHandler = { connection in
                    bridge.accept(connection)
                }
                listener.start(queue: .global(qos: .userInitiated))
                bridge.retainListener(listener)
            }
        } onCancel: {
            listener.cancel()
        }
    }
}

private final class ResumeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<OAuthCallback, Error>?
    private var resumed = false

    init(_ continuation: CheckedContinuation<OAuthCallback, Error>) {
        self.continuation = continuation
    }

    func resume(returning value: OAuthCallback) {
        take()?.resume(returning: value)
    }

    func resume(throwing error: Error) {
        take()?.resume(throwing: error)
    }

    private func take() -> CheckedContinuation<OAuthCallback, Error>? {
        lock.lock()
        defer { lock.unlock() }
        guard !resumed else { return nil }
        resumed = true
        let continuation = self.continuation
        self.continuation = nil
        return continuation
    }
}

private final class ConnectionBridge: @unchecked Sendable {
    private let box: ResumeBox
    private var listener: NWListener?

    init(box: ResumeBox, listener: NWListener) {
        self.box = box
        self.listener = listener
    }

    func retainListener(_ listener: NWListener) {
        self.listener = listener
    }

    func accept(_ connection: NWConnection) {
        connection.start(queue: .global(qos: .userInitiated))
        var buffer = Data()
        func receive() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8_192) { data, _, isComplete, _ in
                if let data { buffer.append(data) }
                let headerEnded = buffer.range(of: Data("\r\n\r\n".utf8)) != nil
                if headerEnded || isComplete || buffer.count >= 8_192 {
                    self.handle(buffer, connection: connection)
                } else {
                    receive()
                }
            }
        }
        receive()
    }

    private func handle(_ buffer: Data, connection: NWConnection) {
        let text = String(decoding: buffer, as: UTF8.self)
        guard let request = HTTPRequestLine.parse(text), request.path == OAuthEndpoints.redirectPath else {
            send(connection, status: 404, body: "Not found")
            return
        }
        var components = URLComponents()
        components.percentEncodedQuery = request.query
        let items = components.queryItems ?? []
        let error = items.first { $0.name == "error" }?.value
        if error == "access_denied" {
            send(connection, status: 200, body: Self.page("Sign-in was not completed. You can close this window."))
            box.resume(throwing: LoopbackOAuthError.accessDenied)
            listener = nil
            return
        }
        let code = items.first { $0.name == "code" }?.value ?? ""
        let state = items.first { $0.name == "state" }?.value ?? ""
        guard !code.isEmpty, !state.isEmpty else {
            send(connection, status: 400, body: Self.page("Sign-in was not completed. You can close this window."))
            box.resume(throwing: LoopbackOAuthError.missingCode)
            listener = nil
            return
        }
        send(connection, status: 200, body: Self.page("Signed in. You can close this window and return to Grok Usage."))
        box.resume(returning: OAuthCallback(code: code, state: state))
        listener = nil
    }

    private func send(_ connection: NWConnection, status: Int, body: String) {
        let payload = Data(body.utf8)
        let reason = status == 200 ? "OK" : (status == 404 ? "Not Found" : "Bad Request")
        let header = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(payload.count)\r\nConnection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(payload)
        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private static func page(_ message: String) -> String {
        """
        <!DOCTYPE html>
        <html lang="en"><head><meta charset="utf-8"><title>Grok Usage</title></head>
        <body style="font-family: -apple-system, sans-serif; padding: 2rem;"><p>\(message)</p></body></html>
        """
    }
}

private struct HTTPRequestLine {
    var path: String
    var query: String

    static func parse(_ raw: String) -> HTTPRequestLine? {
        guard let line = raw.split(separator: "\r\n", maxSplits: 1, omittingEmptySubsequences: false).first else {
            return nil
        }
        let parts = line.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET" else { return nil }
        let target = String(parts[1])
        if let mark = target.firstIndex(of: "?") {
            return HTTPRequestLine(path: String(target[..<mark]), query: String(target[target.index(after: mark)...]))
        }
        return HTTPRequestLine(path: target, query: "")
    }
}
#endif
