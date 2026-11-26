import Foundation
import Network
import TVRemoteCore
@testable import TVRemoteNetworking
import Testing

@Suite @MainActor
struct PairingTests {
    @Test func testInvitationHasRandomKeyAndRoundTrips() throws {
        let credential = try PairingCredential.create()
        let other = try PairingCredential.create()
        #expect(credential.secret.count == 32)
        #expect(credential.secret != other.secret)
        #expect(try PairingCredential(invitation: credential.invitation) == credential)
        #expect(throws: PairingError.self) { try PairingCredential(invitation: credential.invitation + "x") }
        #expect(throws: PairingError.self) { try PairingCredential(invitation: "123456") }
    }

    @Test func testRejectsWrongKeyPairsReopensAndRevokesOverRealTLS() async throws {
        let macVault = MemoryVault()
        let phoneVault = MemoryVault()
        let payload = RemoteSnapshot(
            guide: [], setups: [],
            slots: [SlotState(position: .bottom, title: "Fixture", phase: .closed, canRetry: true)],
            bridgeStatus: "Fixture bridge", guideUpdatedAt: nil
        )
        var mutations: [RemoteAction] = []
        let makeServer = {
            PhonePairingServer(vault: macVault, announcesService: false) { request in
                if request.action != .snapshot { mutations.append(request.action) }
                return RemoteResponse(id: request.id, snapshot: payload)
            }
        }
        var mac = makeServer()
        defer { mac.close() }
        let makeClient = { (vault: MemoryVault) in
            PhoneRemoteClient(vault: vault) { _ in
                mac.listeningPort.map { .hostPort(host: "127.0.0.1", port: $0) }
            }
        }

        mac.beginPairing()
        try await waitUntil("Mac opened its pairing listener") { mac.state == .pairing }
        let token = try #require(mac.invitation)
        let invitation = try PairingCredential(invitation: token)
        let guessed = PairingCredential(id: invitation.id, secret: try PairingCredential.create().secret)
        let intruder = makeClient(MemoryVault())
        intruder.pair(invitation: guessed.invitation, deviceName: "Untrusted phone")
        try await waitUntil("wrong key was rejected") { intruder.state == .authenticationFailed }
        intruder.suspend()
        #expect(macVault.value == nil)
        #expect(mac.invitation == token)

        let phone = makeClient(phoneVault)
        phone.pair(invitation: token, deviceName: "Test phone")
        try await waitUntil("phone enrolled and connected") { phone.state == .connected }
        #expect(mac.state == .connected)
        #expect(mac.pairedDeviceName == "Test phone")
        #expect(mac.invitation == nil)
        #expect(phoneVault.value == macVault.value)
        #expect(macVault.value?.credential != invitation)
        #expect(phone.snapshot == payload)

        // Closing and recreating the apps uses the durable credential and reads the Mac session.
        phone.suspend()
        mac.close()
        mac = makeServer()
        mac.open()
        try await waitUntil("Mac reopened with the durable credential") { mac.state == .ready }
        let reopenedPhone = makeClient(phoneVault)
        defer { reopenedPhone.suspend() }
        reopenedPhone.resume()
        try await waitUntil("phone reconnected with the durable credential") { reopenedPhone.state == .connected }
        #expect(reopenedPhone.snapshot == payload)
        #expect(mutations.isEmpty)

        reopenedPhone.send(.retry(.bottom))
        try await waitUntil("retry request completed") { !reopenedPhone.isSending }
        #expect(mutations == [.retry(.bottom)])

        mac.revokePairing()
        #expect(macVault.value == nil)
        #expect(mac.pairedDeviceName == nil)
        #expect(mac.state == .idle)
        reopenedPhone.send(.snapshot)
        try await waitUntil("revocation dropped the connected phone") { reopenedPhone.state != .connected }
        #expect(mutations == [.retry(.bottom)])
    }

    private func waitUntil(_ description: String, _ condition: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(6)
        while !condition() {
            guard .now < deadline else {
                Issue.record("Timed out waiting for \(description).")
                throw PairingError.timedOut
            }
            try await Task.sleep(for: .milliseconds(15))
        }
    }
}

@MainActor
private final class MemoryVault: PairingVault {
    var value: PairedPhone?

    func read() throws -> PairedPhone? { value }
    func write(_ pairing: PairedPhone) throws { value = pairing }
    func remove() throws { value = nil }
}
