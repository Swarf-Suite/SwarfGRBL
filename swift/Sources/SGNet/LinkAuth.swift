// Pairing the two Macs. The hub makes a pairing code, and the agent is given the same code once, in
// Settings. When a link comes up, each side sends a fresh random nonce in its hello, and answers the
// other side's with an HMAC of that nonce keyed by the code. Nothing else on the link is handled until
// both answers check out, so a device on the network without the code can't move the machine, read
// its state or push the real agent off. The code itself never crosses the network.

import CryptoKit
import Foundation

public enum LinkAuth {
    /// No 0/O, 1/I/L: easy to read off one screen and type on another.
    static let alphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")

    /// A new pairing code: 12 characters (about 59 bits), shown as XXXX-XXXX-XXXX.
    public static func newCode() -> String {
        var rng = SystemRandomNumberGenerator()
        let chars = (0..<12).map { _ in alphabet[Int.random(in: 0..<alphabet.count, using: &rng)] }
        return stride(from: 0, to: 12, by: 4).map { String(chars[$0..<$0 + 4]) }.joined(separator: "-")
    }

    /// The code as compared: case, spaces and dashes don't matter.
    public static func normalize(_ code: String) -> String {
        String(code.uppercased().filter { $0.isLetter || $0.isNumber })
    }

    /// A fresh challenge for one link.
    static func nonce() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.base64EncodedString()
    }

    /// The answer to `nonce` from the Mac in `role`. The role is part of it, so a proof can't be
    /// reflected back to the Mac that made the nonce (the two ends always have different roles).
    static func proof(code: String, nonce: String, role: Role) -> String {
        Data(HMAC<SHA256>.authenticationCode(for: message(nonce, role), using: key(code))).base64EncodedString()
    }

    /// Whether `proof` answers `nonce` for a Mac in `role` holding `code` (compared in constant time).
    static func verify(_ proof: String, code: String, nonce: String, role: Role) -> Bool {
        guard !normalize(code).isEmpty, let mac = Data(base64Encoded: proof) else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: message(nonce, role), using: key(code))
    }

    private static func key(_ code: String) -> SymmetricKey { SymmetricKey(data: Data(normalize(code).utf8)) }
    private static func message(_ nonce: String, _ role: Role) -> Data { Data("swarfgrbl-link|\(nonce)|\(role.rawValue)".utf8) }
}
