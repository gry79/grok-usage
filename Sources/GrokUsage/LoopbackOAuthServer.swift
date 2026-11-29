#if canImport(AppKit)
import Foundation
import GrokUsageCore
import Network
import os

enum LoopbackOAuthError: Error {
    case bindFailed
    case timedOut
    case accessDenied
    case missingCode
}

struct OAuthCallback: Equatable, Sendable {
    var code: String
    var state: String
}

/// Listens on the registered loopback redirect (`127.0.0.1:56121/callback` by default).
/// The port comes from `OAuthEndpoints` so there is one place to change it.
enum LoopbackOAuthServer {
    static func waitForCallback(
        timeout: TimeInterval = 180,
        log: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> OAuthCallback {
        try await withThrowingTaskGroup(of: OAuthCallback.self) { group in
            group.addTask {
                try await listen(log: log)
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

    private static func listen(log: @escaping @Sendable (String) -> Void) async throws -> OAuthCallback {
        let endpoint = "\(OAuthEndpoints.redirectHost):\(OAuthEndpoints.redirectPort)"
        guard
            let address = IPv4Address(OAuthEndpoints.redirectHost),
            let nwPort = NWEndpoint.Port(rawValue: UInt16(OAuthEndpoints.redirectPort))
        else {
            log("Loopback listener failed to bind \(endpoint)")
            throw LoopbackOAuthError.bindFailed
        }
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredInterfaceType = .loopback
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(address), port: nwPort)
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            log("Loopback listener failed to bind \(endpoint)")
            throw LoopbackOAuthError.bindFailed
        }

        let bridge = ConnectionBridge(listener: listener, endpoint: endpoint, log: log)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                bridge.start(continuation)
            }
        } onCancel: {
            bridge.cancel()
        }
    }
}

/// Network callbacks are `@Sendable` and run off the main actor. This box is the
/// only object they capture. `os_unfair_lock` stays legal in those callbacks;
/// `NSLock` is unavailable once a function is reachable from an async context.
private final class ResumeBox: @unchecked Sendable {
    private var lock = os_unfair_lock()
    private var continuation: CheckedContinuation<OAuthCallback, Error>?
    private var resumed = false

    func arm(_ continuation: CheckedContinuation<OAuthCallback, Error>) {
        os_unfair_lock_lock(&lock)
        self.continuation = continuation
        os_unfair_lock_unlock(&lock)
    }

    func resume(returning value: OAuthCallback) {
        take()?.resume(returning: value)
    }

    func resume(throwing error: Error) {
        take()?.resume(throwing: error)
    }

    private func take() -> CheckedContinuation<OAuthCallback, Error>? {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        guard !resumed else { return nil }
        resumed = true
        let continuation = self.continuation
        self.continuation = nil
        return continuation
    }
}

private final class ConnectionBridge: @unchecked Sendable {
    private let box = ResumeBox()
    private let endpoint: String
    private let log: @Sendable (String) -> Void
    private var listener: NWListener?
    private var readers: [HTTPReader] = []
    private var lock = os_unfair_lock()
    private var didLogReady = false

    init(listener: NWListener, endpoint: String, log: @escaping @Sendable (String) -> Void) {
        self.listener = listener
        self.endpoint = endpoint
        self.log = log
    }

    func start(_ continuation: CheckedContinuation<OAuthCallback, Error>) {
        box.arm(continuation)
        listener?.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.logReadyOnce()
            case .failed:
                self.log("Loopback listener failed to bind \(self.endpoint)")
                self.box.resume(throwing: LoopbackOAuthError.bindFailed)
            case .cancelled:
                self.box.resume(throwing: CancellationError())
            default:
                break
            }
        }
        listener?.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        listener?.start(queue: .global(qos: .userInitiated))
    }

    private func logReadyOnce() {
        os_unfair_lock_lock(&lock)
        let shouldLog = !didLogReady
        didLogReady = true
        os_unfair_lock_unlock(&lock)
        if shouldLog {
            log("Loopback listener ready on \(endpoint)")
        }
    }

    func cancel() {
        let current = takeListener()
        current?.cancel()
    }

    private func accept(_ connection: NWConnection) {
        let reader = HTTPReader(box: box) { [weak self] in
            self?.cancel()
        }
        os_unfair_lock_lock(&lock)
        readers.append(reader)
        os_unfair_lock_unlock(&lock)
        reader.start(connection)
    }

    private func takeListener() -> NWListener? {
        os_unfair_lock_lock(&lock)
        let current = listener
        listener = nil
        os_unfair_lock_unlock(&lock)
        return current
    }
}

/// One browser connection. The receive buffer lives on this class so the
/// `@Sendable` Network callback does not mutate a captured local variable.
private final class HTTPReader: @unchecked Sendable {
    private let box: ResumeBox
    private let onTerminal: @Sendable () -> Void
    private var buffer = Data()

    init(box: ResumeBox, onTerminal: @escaping @Sendable () -> Void) {
        self.box = box
        self.onTerminal = onTerminal
    }

    func start(_ connection: NWConnection) {
        connection.start(queue: .global(qos: .userInitiated))
        receive(connection)
    }

    private func receive(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8_192) { [weak self] data, _, isComplete, _ in
            guard let self else { return }
            if let data {
                self.buffer.append(data)
            }
            let headerEnded = self.buffer.range(of: Data("\r\n\r\n".utf8)) != nil
            if headerEnded || isComplete || self.buffer.count >= 8_192 {
                self.handle(self.buffer, connection: connection)
            } else {
                self.receive(connection)
            }
        }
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
            onTerminal()
            return
        }
        let code = items.first { $0.name == "code" }?.value ?? ""
        let state = items.first { $0.name == "state" }?.value ?? ""
        guard !code.isEmpty, !state.isEmpty else {
            send(connection, status: 400, body: Self.page("Sign-in was not completed. You can close this window."))
            box.resume(throwing: LoopbackOAuthError.missingCode)
            onTerminal()
            return
        }
        send(connection, status: 200, body: Self.page("Signed in. You can close this window and return to Grok Usage."))
        box.resume(returning: OAuthCallback(code: code, state: state))
        onTerminal()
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
