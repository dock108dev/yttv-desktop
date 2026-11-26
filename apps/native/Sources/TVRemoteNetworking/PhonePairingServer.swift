import Combine
import Foundation
import Network
import TVRemoteCore

public enum PairingServerState: Equatable {
    case idle
    case starting
    case pairing
    case ready
    case connected
    case unavailable

    public var label: String {
        switch self {
        case .idle: "No phone paired"
        case .starting: "Starting local remote"
        case .pairing: "Waiting for phone"
        case .ready: "Waiting for paired phone"
        case .connected: "Phone connected"
        case .unavailable: "Local remote unavailable"
        }
    }
}

@MainActor
public final class PhonePairingServer: ObservableObject {
    @Published public private(set) var state: PairingServerState = .idle
    @Published public private(set) var invitation: String?
    @Published public private(set) var pairedDeviceName: String?
    @Published public private(set) var error: String?

    private let vault: any PairingVault
    private let announcesService: Bool
    private let handler: @MainActor (RemoteRequest) async -> RemoteResponse
    private var listener: NWListener?
    private var listenerID: UUID?
    private var activeCredential: PairingCredential?
    private var invitationCredential: PairingCredential?
    private var expiryTask: Task<Void, Never>?
    private var peers: [UUID: NWConnection] = [:]
    private var activePeer: UUID?

    public convenience init(handler: @escaping @MainActor (RemoteRequest) async -> RemoteResponse) {
        self.init(vault: KeychainPairingVault(account: "mac"), handler: handler)
    }

    init(
        vault: any PairingVault,
        announcesService: Bool = true,
        handler: @escaping @MainActor (RemoteRequest) async -> RemoteResponse
    ) {
        self.vault = vault
        self.announcesService = announcesService
        self.handler = handler
    }

    var listeningPort: NWEndpoint.Port? { listener?.port }

    public func open() {
        guard listener == nil, invitationCredential == nil else { return }
        error = nil
        do {
            if let record = try vault.read() {
                pairedDeviceName = record.name
                activeCredential = record.credential
                try listen(with: record.credential, inviting: false)
            } else {
                pairedDeviceName = nil
                activeCredential = nil
                state = .idle
            }
        } catch {
            state = .unavailable
            self.error = error.localizedDescription
        }
    }

    public func close() {
        stopListening()
        clearInvitation()
        activeCredential = nil
        state = pairedDeviceName == nil ? .idle : .ready
    }

    public func beginPairing() {
        // Always consult persistent pairing, including when this is the first button the owner presses.
        open()
        guard pairedDeviceName == nil, state == .idle else { return }
        do {
            let credential = try PairingCredential.create()
            try listen(with: credential, inviting: true)
            invitationCredential = credential
            invitation = credential.invitation
            expiryTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(300))
                guard !Task.isCancelled else { return }
                self?.cancelPairing()
            }
        } catch {
            state = .unavailable
            self.error = error.localizedDescription
        }
    }

    public func cancelPairing() {
        guard invitationCredential != nil else { return }
        clearInvitation()
        stopListening()
        state = .idle
        error = nil
    }

    public func revokePairing() {
        stopListening()
        clearInvitation()
        activeCredential = nil
        do {
            try vault.remove()
            pairedDeviceName = nil
            error = nil
            state = .idle
        } catch {
            state = .unavailable
            self.error = error.localizedDescription
        }
    }

    private func clearInvitation() {
        expiryTask?.cancel()
        expiryTask = nil
        invitationCredential = nil
        invitation = nil
    }

    private func listen(with credential: PairingCredential, inviting: Bool) throws {
        let parameters = PairingTransport.parameters(for: credential)
        if !announcesService { parameters.requiredInterfaceType = .loopback }
        let listener = try NWListener(using: parameters, on: .any)
        if announcesService {
            listener.service = NWListener.Service(name: credential.serviceName, type: PairingTransport.service)
        }
        let id = UUID()
        self.listener = listener
        listenerID = id
        state = .starting
        listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in self?.listenerDidChange(state, id: id, inviting: inviting) }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                guard let self, self.listenerID == id else {
                    connection.cancel()
                    return
                }
                self.accept(connection, credential: credential, inviting: inviting)
            }
        }
        listener.start(queue: .main)
    }

    private func listenerDidChange(_ newState: NWListener.State, id: UUID, inviting: Bool) {
        guard listenerID == id else { return }
        switch newState {
        case .ready:
            state = inviting ? .pairing : activePeer == nil ? .ready : .connected
            error = nil
        case .waiting(let failure):
            state = .unavailable
            error = "Local network is unavailable (\(failure.localizedDescription))."
        case .failed(let failure):
            stopListening()
            clearInvitation()
            state = .unavailable
            error = "Could not start the local remote (\(failure.localizedDescription))."
        default:
            break
        }
    }

    private func stopListening(keeping keptPeer: UUID? = nil) {
        listenerID = nil
        listener?.cancel()
        listener = nil
        for id in Array(peers.keys) where id != keptPeer { disconnect(id) }
        activePeer = nil
    }

    private func accept(_ connection: NWConnection, credential: PairingCredential, inviting: Bool) {
        // Bound resources for peers that connect without completing TLS.
        guard peers.count < 8 else {
            connection.cancel()
            return
        }
        let id = UUID()
        peers[id] = connection
        connection.stateUpdateHandler = { [weak self] newState in
            Task { @MainActor in
                guard let self, let connection = self.peers[id] else { return }
                switch newState {
                case .ready:
                    connection.stateUpdateHandler = nil
                    guard PairingTransport.isAuthenticated(connection) else {
                        self.disconnect(id)
                        return
                    }
                    if inviting {
                        await self.enroll(id, connection: connection, invitation: credential)
                    } else {
                        await self.serve(id, connection: connection, credential: credential)
                    }
                case .failed, .cancelled:
                    self.disconnect(id)
                default:
                    break
                }
            }
        }
        connection.start(queue: .main)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            // The active authenticated remote can be long-lived. Pairing and handshakes must finish promptly.
            guard let self, self.activePeer != id else { return }
            self.disconnect(id)
        }
    }

    private func enroll(_ id: UUID, connection: NWConnection, invitation: PairingCredential) async {
        defer { disconnect(id) }
        do {
            let message = try await PairingTransport.receive(PhoneMessage.self, on: connection)
            guard peers[id] != nil, invitationCredential == invitation,
                  case .pair(let name) = message else { throw PairingError.invalidMessage }
            let label = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
            let record = PairedPhone(name: label.isEmpty ? "iPhone" : label, credential: try PairingCredential.create())
            try vault.write(record)
            pairedDeviceName = record.name
            activeCredential = record.credential
            clearInvitation()
            stopListening(keeping: id)
            do {
                try listen(with: record.credential, inviting: false)
            } catch {
                state = .unavailable
                self.error = error.localizedDescription
            }
            try await PairingTransport.send(MacMessage.grant(record.credential), on: connection)
            // Acknowledge the phone's receipt before closing the pairing connection.
            _ = try await PairingTransport.receive(PairingAcknowledgment.self, on: connection)
        } catch {
            // Failures from unrelated discovery clients must not replace the owner's pairing state.
            if case PairingError.security = error { self.error = error.localizedDescription }
        }
    }

    private func serve(_ id: UUID, connection: NWConnection, credential: PairingCredential) async {
        defer { disconnect(id) }
        guard activeCredential == credential else { return }
        if let previous = activePeer { disconnect(previous) }
        activePeer = id
        state = .connected
        do {
            while activePeer == id, activeCredential == credential {
                let message = try await PairingTransport.receive(PhoneMessage.self, on: connection)
                guard activePeer == id, activeCredential == credential,
                      case .request(let request) = message else { return }
                let response = await handler(request)
                guard activePeer == id, activeCredential == credential else { return }
                try await PairingTransport.send(MacMessage.response(response), on: connection)
            }
        } catch {
            // Reconnection gets an authoritative snapshot after this connection closes.
        }
    }

    private func disconnect(_ id: UUID) {
        peers.removeValue(forKey: id)?.cancel()
        if activePeer == id {
            activePeer = nil
            if listener != nil, state == .connected { state = .ready }
        }
    }
}

struct PairingAcknowledgment: Codable {
    let received: Bool
}
