import Foundation
import Security

struct PairingCredential: Codable, Equatable {
    let id: UUID
    let secret: Data

    var serviceName: String { "TV Remote " + id.uuidString.lowercased() }

    static func create() throws -> Self {
        var bytes = Data(count: 32)
        let status = bytes.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else { throw PairingError.security(status) }
        return Self(id: UUID(), secret: bytes)
    }

    var invitation: String {
        let encoded = secret.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "TVR1.\(id.uuidString).\(encoded)"
    }

    init(id: UUID, secret: Data) {
        self.id = id
        self.secret = secret
    }

    init(invitation: String) throws {
        let trimmed = invitation.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.utf8.count == 85 else { throw PairingError.invalidInvitation }
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "TVR1", let id = UUID(uuidString: String(parts[1])),
              parts[2].count == 43,
              let secret = Data(base64Encoded: parts[2]
                .replacingOccurrences(of: "-", with: "+")
                .replacingOccurrences(of: "_", with: "/") + "="),
              secret.count == 32 else { throw PairingError.invalidInvitation }
        self.init(id: id, secret: secret)
    }
}

struct PairedPhone: Codable, Equatable {
    let name: String
    let credential: PairingCredential
}

enum PairingError: LocalizedError {
    case invalidInvitation
    case invalidMessage
    case closed
    case timedOut
    case peerRejected
    case security(OSStatus)

    var errorDescription: String? {
        switch self {
        case .invalidInvitation: "Scan or paste the complete invitation from TV Remote on your Mac."
        case .invalidMessage: "The other device sent an invalid TV Remote message."
        case .closed: "The connection to TV Remote closed."
        case .timedOut: "The Mac did not respond. Make sure TV Remote is open on the same network."
        case .peerRejected: "The Mac could not authenticate. The invitation may have expired or the pairing may have been revoked."
        case .security(let status): "TV Remote could not access its pairing in Keychain (\(status))."
        }
    }
}

@MainActor
protocol PairingVault {
    func read() throws -> PairedPhone?
    func write(_ pairing: PairedPhone) throws
    func remove() throws
}

@MainActor
struct KeychainPairingVault: PairingVault {
    let account: String

    private var item: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "local.yttvdesktop.tvremote.pairing.v1",
            kSecAttrAccount as String: account,
        ]
    }

    func read() throws -> PairedPhone? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = result as? Data else {
            throw PairingError.security(status)
        }
        let pairing = try JSONDecoder().decode(PairedPhone.self, from: bytes)
        guard pairing.credential.secret.count == 32 else { throw PairingError.invalidMessage }
        return pairing
    }

    func write(_ pairing: PairedPhone) throws {
        let bytes = try JSONEncoder().encode(pairing)
        var entry = item
        entry[kSecValueData as String] = bytes
        #if os(iOS)
        entry[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #endif
        let added = SecItemAdd(entry as CFDictionary, nil)
        if added == errSecSuccess { return }
        guard added == errSecDuplicateItem else { throw PairingError.security(added) }
        let status = SecItemUpdate(item as CFDictionary, [kSecValueData as String: bytes] as CFDictionary)
        guard status == errSecSuccess else { throw PairingError.security(status) }
    }

    func remove() throws {
        let status = SecItemDelete(item as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw PairingError.security(status)
        }
    }
}
