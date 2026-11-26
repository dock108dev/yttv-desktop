import Foundation
import Network

/// Serves a single preparation page on loopback. Its destination is released only
/// after the caller has identified and placed the Chrome window.
@MainActor
final class BrowserWindowHandoff {
    private enum RedirectState {
        case waiting, available, sending, delivered, failed
    }

    private struct Peer {
        let connection: NWConnection
        let deadline: Task<Void, Never>
    }

    let title: String
    private let path: String
    private let destination: URL
    private let listener: NWListener
    private var port: NWEndpoint.Port?
    private var peers: [UUID: Peer] = [:]
    private var stopped = false
    private var listenerFailed = false
    private var redirectState: RedirectState = .waiting
    var didRedirect: Bool { redirectState == .delivered }

    init(destination: URL) throws {
        guard destination.scheme == "https", destination.user == nil, destination.password == nil,
              destination.port == nil, let host = destination.host?.lowercased(),
              ["tv.youtube.com", "www.youtube.com", "www.netflix.com", "primevideo.com", "www.primevideo.com", "amazon.com", "www.amazon.com"].contains(host),
              !destination.absoluteString.contains("\r"), !destination.absoluteString.contains("\n")
        else { throw MacBrowser.Failure.unsupportedURL }
        let token = UUID().uuidString
        title = "TV Remote preparing \(token)"
        path = "/prepare/\(token)"
        self.destination = destination
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() async throws -> URL {
        listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self, !self.stopped else { return }
                switch state {
                case .ready: self.port = self.listener.port
                case .failed, .cancelled: self.listenerFailed = true
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                guard let self else { connection.cancel(); return }
                self.accept(connection)
            }
        }
        listener.start(queue: .main)
        do {
            try await wait(seconds: 3) { self.port != nil }
            guard let port, let url = URL(string: "http://127.0.0.1:\(port.rawValue)\(path)") else {
                throw MacBrowser.Failure.handoff
            }
            return url
        } catch {
            stop()
            throw error
        }
    }

    func redirect() async throws {
        guard redirectState == .waiting else { throw MacBrowser.Failure.handoff }
        redirectState = .available
        try await wait(seconds: 5) { self.didRedirect }
    }

    func stop() {
        stopped = true
        listener.cancel()
        for id in Array(peers.keys) { disconnect(id) }
    }

    private func wait(seconds: Int, until satisfied: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        while !satisfied() {
            guard !stopped, !listenerFailed, redirectState != .failed, ContinuousClock.now < deadline else {
                throw MacBrowser.Failure.handoff
            }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private func accept(_ connection: NWConnection) {
        guard !stopped, peers.count < 8 else { connection.cancel(); return }
        let id = UUID()
        let timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) }
            catch { return }
            self?.disconnect(id)
        }
        peers[id] = Peer(connection: connection, deadline: timeout)
        connection.start(queue: .main)
        receive(id, buffered: Data())
    }

    private func receive(_ id: UUID, buffered: Data) {
        guard let peer = peers[id] else { return }
        peer.connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, complete, error in
            Task { @MainActor in
                guard let self, self.peers[id] != nil else { return }
                guard error == nil, let data else { self.disconnect(id); return }
                let request = buffered + data
                guard request.count <= 16_384 else { self.disconnect(id); return }
                if let boundary = request.range(of: Data("\r\n\r\n".utf8)) {
                    self.respond(to: String(decoding: request[..<boundary.lowerBound], as: UTF8.self), peerID: id)
                } else if complete {
                    self.disconnect(id)
                } else {
                    self.receive(id, buffered: request)
                }
            }
        }
    }

    private func respond(to headers: String, peerID: UUID) {
        guard let peer = peers[peerID] else { return }
        let status: String
        let content: String
        let location: String
        let sendsRedirect: Bool
        if !isPreparationRequest(headers) {
            (status, content, location, sendsRedirect) = ("404 Not Found", "", "", false)
        } else {
            switch redirectState {
            case .waiting:
                status = "200 OK"
                content = """
                    <!doctype html><meta charset="UTF-8">
                    <meta http-equiv="refresh" content="1;url=\(path)">
                    <title>\(title)</title><p>Opening your viewing window…</p>
                    """
                location = ""
                sendsRedirect = false
            case .available:
                redirectState = .sending
                (status, content, location, sendsRedirect) = ("303 See Other", "", "Location: \(destination.absoluteString)\r\n", true)
            case .sending, .delivered, .failed:
                (status, content, location, sendsRedirect) = ("410 Gone", "", "", false)
            }
        }
        let head = "HTTP/1.1 \(status)\r\n\(location)Content-Type: text/html; charset=utf-8\r\n"
            + "Cache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nContent-Security-Policy: default-src 'none'\r\n"
            + "X-Content-Type-Options: nosniff\r\nContent-Length: \(content.utf8.count)\r\nConnection: close\r\n\r\n"
        peer.connection.send(content: Data((head + content).utf8), completion: .contentProcessed { [weak self] error in
            Task { @MainActor in
                guard let self, !self.stopped else { return }
                // `.contentProcessed` confirms the redirect was handed to the local transport.
                // The provider can still require the owner to sign in or start playback.
                if sendsRedirect { self.redirectState = error == nil ? .delivered : .failed }
                self.disconnect(peerID)
            }
        })
    }

    private func isPreparationRequest(_ headers: String) -> Bool {
        guard let port else { return false }
        let lines = headers.components(separatedBy: "\r\n")
        guard lines.first == "GET \(path) HTTP/1.1" else { return false }
        let hosts = lines.dropFirst().compactMap { line -> String? in
            guard let separator = line.firstIndex(of: ":"),
                  line[..<separator].caseInsensitiveCompare("Host") == .orderedSame else { return nil }
            return line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
        }
        return hosts == ["127.0.0.1:\(port.rawValue)"]
    }

    private func disconnect(_ id: UUID) {
        guard let peer = peers.removeValue(forKey: id) else { return }
        peer.deadline.cancel()
        peer.connection.cancel()
    }
}
