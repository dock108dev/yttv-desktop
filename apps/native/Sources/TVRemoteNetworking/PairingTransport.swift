import Dispatch
import Foundation
import Network
import Security
import TVRemoteCore

enum PairingTransport {
    static let service = "_tvremote._tcp"
    // ECDHE-PSK supplies forward secrecy. The invitation and stored secret are cryptographic random values.
    private static let cipher = tls_ciphersuite_t(rawValue: TLS_ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256)!
    private static let maxFrameLength = 4 * 1024 * 1024
    private static let protocolIdentity = Data("tvremote-relay-v1".utf8)

    static func parameters(for credential: PairingCredential) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_append_tls_ciphersuite(options, cipher)
        sec_protocol_options_set_tls_resumption_enabled(options, false)
        let key = credential.secret.withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = protocolIdentity.withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(options, key as __DispatchData, identity as __DispatchData)

        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        return NWParameters(tls: tls, tcp: tcp)
    }

    static func isAuthenticated(_ connection: NWConnection) -> Bool {
        guard let tls = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata else {
            return false
        }
        return sec_protocol_metadata_get_negotiated_tls_ciphersuite(tls.securityProtocolMetadata) == cipher
    }

    static func send<Value: Encodable>(_ value: Value, on connection: NWConnection) async throws {
        let payload = try JSONEncoder().encode(value)
        guard (1...maxFrameLength).contains(payload.count) else { throw PairingError.invalidMessage }
        var size = UInt32(payload.count).bigEndian
        var frame = withUnsafeBytes(of: &size) { Data($0) }
        frame.append(payload)
        let _: Void = try await withCheckedThrowingContinuation { finish in
            connection.send(content: frame, completion: .contentProcessed { error in
                if let error { finish.resume(throwing: error) }
                else { finish.resume() }
            })
        }
    }

    static func receive<Value: Decodable>(_ type: Value.Type, on connection: NWConnection) async throws -> Value {
        let header = try await receive(count: 4, on: connection)
        let length = header.reduce(0) { ($0 << 8) | Int($1) }
        guard (1...maxFrameLength).contains(length) else { throw PairingError.invalidMessage }
        let payload = try await receive(count: length, on: connection)
        return try JSONDecoder().decode(type, from: payload)
    }

    private static func receive(count: Int, on connection: NWConnection) async throws -> Data {
        try await withCheckedThrowingContinuation { finish in
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { bytes, _, _, error in
                if let error { finish.resume(throwing: error) }
                else if let bytes, bytes.count == count { finish.resume(returning: bytes) }
                else { finish.resume(throwing: PairingError.closed) }
            }
        }
    }
}

enum PhoneMessage: Codable {
    case pair(name: String)
    case request(RemoteRequest)
}

enum MacMessage: Codable {
    case grant(PairingCredential)
    case response(RemoteResponse)
}
