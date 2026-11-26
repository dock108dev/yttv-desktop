import Combine
import Foundation
import Network
import TVRemoteCore

public enum PhoneConnectionState: Equatable {
    case unpaired
    case discovering
    case connecting
    case connected
    case macUnavailable
    case permissionRequired
    case authenticationFailed
    case inactive
}

@MainActor
public final class PhoneRemoteClient: ObservableObject {
    @Published public private(set) var state: PhoneConnectionState = .unpaired
    @Published public private(set) var snapshot: RemoteSnapshot?
    @Published public private(set) var paired = false
    @Published public private(set) var isSending = false
    @Published public private(set) var message: String?

    private let vault: any PairingVault
    private let endpointForService: (@MainActor (String) -> NWEndpoint?)?
    private var record: PairedPhone?
    private var inviting: PairedPhone?
    private var didRestore = false
    private var enabled = false
    private var browser: NWBrowser?
    private var browserID: UUID?
    private var endpoints: [NWEndpoint] = []
    private var nextEndpoint = 0
    private var connection: NWConnection?
    private var connectionID: UUID?
    private var connectionTimeout: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var mutation: RemoteAction?
    private var exchanging = false

    public convenience init() {
        self.init(vault: KeychainPairingVault(account: "iphone"))
    }

    init(
        vault: any PairingVault,
        endpointForService: (@MainActor (String) -> NWEndpoint?)? = nil
    ) {
        self.vault = vault
        self.endpointForService = endpointForService
    }

    public func resume() {
        guard !enabled else { return }
        enabled = true
        if !didRestore {
            do {
                record = try vault.read()
                didRestore = true
                paired = record != nil
            } catch {
                message = error.localizedDescription
            }
        }
        discover()
    }

    public func suspend() {
        enabled = false
        stopNetwork()
        state = paired || inviting != nil ? .inactive : .unpaired
    }

    public func pair(invitation: String, deviceName: String) {
        guard !paired else { return }
        do {
            let credential = try PairingCredential(invitation: invitation)
            let proposed = String(deviceName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
            stopNetwork()
            inviting = PairedPhone(name: proposed.isEmpty ? "iPhone" : proposed, credential: credential)
            message = nil
            enabled = true
            discover()
        } catch {
            message = error.localizedDescription
        }
    }

    public func retryConnection() {
        stopNetwork()
        message = nil
        discover()
    }

    public func forget() {
        stopNetwork()
        do {
            try vault.remove()
            record = nil
            inviting = nil
            paired = false
            snapshot = nil
            message = nil
            state = .unpaired
        } catch {
            state = .inactive
            message = error.localizedDescription
        }
    }

    public func send(_ action: RemoteAction) {
        guard state == .connected, let id = connectionID, !isSending else { return }
        if case .snapshot = action {
            if !exchanging { poll(id: id) }
            return
        }
        isSending = true
        message = nil
        mutation = action
        poll(id: id)
    }

    private func discover() {
        guard enabled else { return }
        guard let target = (record ?? inviting)?.credential else {
            state = .unpaired
            return
        }
        state = .discovering
        let id = UUID()
        browserID = id
        if let endpointForService {
            if let endpoint = endpointForService(target.serviceName) {
                endpoints = [endpoint]
                connect()
            } else {
                state = .macUnavailable
                retry()
            }
            return
        }
        let browser = NWBrowser(for: .bonjour(type: PairingTransport.service, domain: "local."), using: .tcp)
        self.browser = browser
        browser.stateUpdateHandler = { [weak self] newState in
            Task { @MainActor in
                guard let self, self.browserID == id else { return }
                switch newState {
                case .ready:
                    self.connect()
                case .waiting(let error), .failed(let error):
                    self.handleDiscoveryError(error)
                default:
                    break
                }
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in
                guard let self, self.browserID == id else { return }
                let previouslyEmpty = self.endpoints.isEmpty
                self.endpoints = results.map(\.endpoint).filter { endpoint in
                    guard case .service(let name, _, _, _) = endpoint else { return false }
                    return name.caseInsensitiveCompare(target.serviceName) == .orderedSame
                }.sorted { $0.debugDescription < $1.debugDescription }
                if self.endpoints.isEmpty, self.connection == nil {
                    self.state = .macUnavailable
                } else if previouslyEmpty {
                    self.connect()
                }
            }
        }
        browser.start(queue: .main)
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self, self.browserID == id,
                  self.state == .discovering else { return }
            self.state = .macUnavailable
        }
    }

    private func handleDiscoveryError(_ error: NWError) {
        // -65570 is kDNSServiceErr_PolicyDenied, returned by Bonjour when local network access is denied.
        if error == .dns(-65570) || error == .posix(.EACCES) {
            state = .permissionRequired
        } else if connection == nil {
            state = .macUnavailable
        }
    }

    private func connect() {
        guard enabled, connection == nil, !endpoints.isEmpty,
              let target = (record ?? inviting)?.credential else { return }
        retryTask?.cancel()
        state = .connecting
        let endpoint = endpoints[nextEndpoint % endpoints.count]
        nextEndpoint = (nextEndpoint + 1) % endpoints.count
        let connection = NWConnection(to: endpoint, using: PairingTransport.parameters(for: target))
        let id = UUID()
        self.connection = connection
        connectionID = id
        connection.stateUpdateHandler = { [weak self] newState in
            Task { @MainActor in
                guard let self, self.connectionID == id else { return }
                switch newState {
                case .ready:
                    guard PairingTransport.isAuthenticated(connection) else {
                        self.dropped(id: id, error: PairingError.peerRejected)
                        return
                    }
                    if let invitation = self.inviting, !self.paired {
                        await self.completePairing(id: id, connection: connection, invitation: invitation)
                    } else {
                        self.poll(id: id)
                    }
                case .waiting(let error):
                    if error == .dns(-65570) || error == .posix(.EACCES) {
                        self.dropped(id: id, error: error)
                        self.state = .permissionRequired
                    } else if case .tls = error {
                        self.dropped(id: id, error: error)
                    }
                case .failed(let error):
                    self.dropped(id: id, error: error)
                case .cancelled:
                    self.dropped(id: id, error: PairingError.closed)
                default:
                    break
                }
            }
        }
        connection.start(queue: .main)
        connectionTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            self?.dropped(id: id, error: PairingError.timedOut)
        }
    }

    private func completePairing(id: UUID, connection: NWConnection, invitation: PairedPhone) async {
        do {
            try await PairingTransport.send(PhoneMessage.pair(name: invitation.name), on: connection)
            let message = try await PairingTransport.receive(MacMessage.self, on: connection)
            guard connectionID == id else { return }
            guard case .grant(let credential) = message, credential.secret.count == 32,
                  credential.id != invitation.credential.id else { throw PairingError.invalidMessage }
            let record = PairedPhone(name: invitation.name, credential: credential)
            try vault.write(record)
            self.record = record
            inviting = nil
            paired = true
            // The credential is already durable even if this acknowledgement is interrupted.
            try? await PairingTransport.send(PairingAcknowledgment(received: true), on: connection)
            guard connectionID == id else { return }
            stopNetwork()
            discover()
        } catch {
            dropped(id: id, error: error)
        }
    }

    private func poll(id: UUID) {
        guard connectionID == id, let connection, !exchanging else { return }
        pollTask?.cancel()
        connectionTimeout?.cancel()
        exchanging = true
        let action = mutation ?? .snapshot
        let isMutation = mutation != nil
        mutation = nil
        let request = RemoteRequest(id: UUID(), action: action)
        let timeout = Task { [weak self] in
            // A session Start can wait for the Chrome worker to resolve live channels.
            try? await Task.sleep(for: .seconds(isMutation ? 70 : 12))
            guard !Task.isCancelled else { return }
            self?.dropped(id: id, error: PairingError.timedOut)
        }
        Task { [weak self] in
            guard let self else { return }
            defer { timeout.cancel() }
            do {
                try await PairingTransport.send(PhoneMessage.request(request), on: connection)
                let reply = try await PairingTransport.receive(MacMessage.self, on: connection)
                guard connectionID == id else { return }
                guard case .response(let response) = reply, response.id == request.id else {
                    throw PairingError.invalidMessage
                }
                snapshot = response.snapshot
                state = .connected
                exchanging = false
                if isMutation {
                    isSending = false
                    message = response.message ?? (response.success ? nil : "The Mac could not complete that command.")
                }
                if mutation != nil {
                    poll(id: id)
                } else {
                    schedulePoll(id: id)
                }
            } catch {
                dropped(id: id, error: error)
            }
        }
    }

    private func schedulePoll(id: UUID) {
        pollTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.poll(id: id)
        }
    }

    private func dropped(id: UUID, error: any Error) {
        guard connectionID == id else { return }
        let wasSending = isSending
        let wasConnected = state == .connected
        stopConnection()
        if wasSending {
            message = "Connection lost while sending. Check the session before trying again."
        } else if !wasConnected, let networkError = error as? NWError, case .tls = networkError {
            state = .authenticationFailed
        } else if !wasConnected, case PairingError.peerRejected = error {
            state = .authenticationFailed
        } else if case PairingError.security = error {
            message = error.localizedDescription
        }
        if state != .authenticationFailed { state = .macUnavailable }
        retry()
    }

    private func retry() {
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self, self.connection == nil,
                  self.state != .permissionRequired else { return }
            if self.endpointForService != nil {
                self.discover()
            } else {
                self.connect()
            }
        }
    }

    private func stopConnection() {
        connectionID = nil
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        connectionTimeout?.cancel()
        connectionTimeout = nil
        pollTask?.cancel()
        pollTask = nil
        exchanging = false
        isSending = false
        mutation = nil
    }

    private func stopNetwork() {
        browserID = nil
        browser?.cancel()
        browser = nil
        retryTask?.cancel()
        retryTask = nil
        endpoints = []
        nextEndpoint = 0
        stopConnection()
    }
}
