// The optional PIN asked for before a job starts. It keeps other people at either Mac from starting the machine by
// accident; it isn't strong security (a short PIN can be guessed by someone with the library file). Only a salted hash
// is kept, in MachineConfig, so both Macs ask for the same one.

import CryptoKit
import Foundation

/// Why `pin` can't be used as a start PIN, or nil when it can.
public func startPinProblem(_ pin: String) -> String? {
    pin.count >= 4 && pin.count <= 12 && pin.allSatisfy { $0.isASCII && $0.isNumber } ? nil : "Use 4 to 12 digits"
}

/// What's stored for a PIN: `<salt>:<hash>`.
public func hashStartPin(_ pin: String, salt: String = UUID().uuidString) -> String {
    let digest = SHA256.hash(data: Data("\(salt):\(pin)".utf8))
    return "\(salt):" + digest.map { String(format: "%02x", $0) }.joined()
}

extension MachineConfig {
    public var needsStartPin: Bool { startPin?.isEmpty == false }

    /// Whether `pin` is the start PIN (always, when none is set).
    public func acceptsStartPin(_ pin: String?) -> Bool {
        guard let stored = startPin, !stored.isEmpty else { return true }
        guard let pin, let salt = stored.split(separator: ":").first else { return false }
        return hashStartPin(pin, salt: String(salt)) == stored
    }
}
