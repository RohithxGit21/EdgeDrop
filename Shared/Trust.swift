import CryptoKit
import Foundation
import Security

/// Pairing and per-connection proof between an iPhone and its Mac.
///
/// Pairing: the Mac shows a one-time 6-digit code. The iPhone proves it knows the code; the Mac
/// proves it too and hands over a fresh 256-bit key inside the encrypted session.
/// After that, every connection is proven with that key, both ways, and nothing else is accepted.
enum Trust {
    /// Sent by the iPhone as the MultipeerConnectivity invitation context.
    struct Invite: Codable {
        var phone: String
        var mac: String         // the Mac this invite is for, so it can't be replayed at another Mac
        var nonce: String
        var ts: Int             // seconds since 1970; stale invites are refused
        var pairing: Bool
        var proof = Data()
    }

    static let maxAge = 120   // seconds of clock difference / delay allowed

    static func newCode() -> String { String(format: "%06d", Int.random(in: 0...999_999)) }
    static func newKey() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }
    static func codeKey(_ code: String) -> SymmetricKey {
        SymmetricKey(data: SHA256.hash(data: Data("edgedrop-pair|\(code)".utf8)))
    }

    static func makeInvite(phone: String, mac: String, key: SymmetricKey, pairing: Bool, now: Date = Date()) -> Invite {
        var invite = Invite(phone: phone, mac: mac, nonce: UUID().uuidString, ts: Int(now.timeIntervalSince1970), pairing: pairing)
        invite.proof = sign(key, fields(invite))
        return invite
    }

    /// Proof, target Mac and freshness. The caller also refuses reused nonces.
    static func check(_ invite: Invite, mac: String, key: SymmetricKey, now: Date = Date()) -> Bool {
        invite.mac == mac
            && abs(Int(now.timeIntervalSince1970) - invite.ts) <= maxAge
            && HMAC<SHA256>.isValidAuthenticationCode(invite.proof, authenticating: Data(fields(invite).joined(separator: "|").utf8), using: key)
    }

    /// The Mac's answer: proves it holds the same key, for this exact invite.
    static func helloProof(key: SymmetricKey, mac: String, nonce: String) -> Data { sign(key, ["mac", mac, nonce]) }

    static func checkHello(_ proof: Data, key: SymmetricKey, mac: String, nonce: String) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(proof, authenticating: Data(["mac", mac, nonce].joined(separator: "|").utf8), using: key)
    }

    private static func fields(_ i: Invite) -> [String] { ["phone", i.phone, i.mac, i.nonce, String(i.ts), String(i.pairing)] }

    private static func sign(_ key: SymmetricKey, _ parts: [String]) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data(parts.joined(separator: "|").utf8), using: key))
    }
}

/// What the Mac trusts: its own ID and one key per paired iPhone.
struct MacTrust: Codable {
    var id = UUID().uuidString
    var phones: [String: Data] = [:]
}

/// What the iPhone trusts: its own ID and the paired Mac with its key.
struct PhoneTrust: Codable {
    var id = UUID().uuidString
    var mac: String?
    var key: Data?
}

/// Pairing keys live in the Keychain, not in a plain file.
enum Keychain {
    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "EdgeDrop",
         kSecAttrAccount as String: account]
    }

    static func load<T: Decodable>(_ type: T.Type, _ account: String) -> T? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func save<T: Encodable>(_ value: T, _ account: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        SecItemDelete(query(account) as CFDictionary)
        var q = query(account)
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}
