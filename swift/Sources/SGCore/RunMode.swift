// Test runs: run a program shallower than planned (limit depth), in the air above the work (air cut), or only
// through GRBL's parser (check mode), without changing the file or the machine's work zero.
//
// Depth and air cut rewrite Z words as the program is sent: each line stays a line (so line numbers, resume and
// progress still match the file), and nothing on the machine changes, so a stopped test run leaves nothing behind.

import Foundation

public struct RunMode: Codable, Equatable, Sendable {
    /// Limit depth: the program's Z never goes below this (work Z, mm). Moves below it are raised to it.
    public var minZ: Double?
    /// Air cut: every Z the program moves to is this much higher (mm).
    public var raiseZ: Double?
    /// The program's spindle starts (M3/M4) are left out: the spindle stays off.
    public var spindleOff: Bool?
    /// Check mode (`$C`): GRBL parses every line and reports errors without moving.
    public var check: Bool?

    public init(minZ: Double? = nil, raiseZ: Double? = nil, spindleOff: Bool? = nil, check: Bool? = nil) {
        self.minZ = minZ
        self.raiseZ = raiseZ
        self.spindleOff = spindleOff
        self.check = check
    }

    public static let airCutDefault = 10.0

    /// Anything that changes the program (check mode sends it unchanged).
    public var rewrites: Bool { minZ != nil || (raiseZ ?? 0) != 0 || spindleOff == true }
    public var isCheck: Bool { check == true }
    public var isNormal: Bool { !rewrites && !isCheck }

    /// Short label for the job panel and history ("Air cut +10 mm", "Depth ≥ Z −1.5", "Check").
    public var label: String? {
        if isCheck { return "Check ($C)" }
        var parts: [String] = []
        if let r = raiseZ, r != 0 { parts.append("Air cut +\(jsNumber(r)) mm") }
        if let m = minZ { parts.append("Depth limited to Z \(jsNumber(m))") }
        if spindleOff == true { parts.append("spindle off") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// The program's extents after the change: what the travel check sees.
    public func bounds(_ b: Bounds?) -> Bounds? {
        guard var b else { return nil }
        if let m = minZ {
            b.min[2] = max(b.min[2], m)
            b.max[2] = max(b.max[2], m)
        }
        if let r = raiseZ {
            b.min[2] += r
            b.max[2] += r
        }
        return b
    }

    /// Why the mode can't be used, if it can't: a limit above the whole program, a raise that isn't up.
    public func problem(cutBounds: Bounds?) -> String? {
        if let r = raiseZ, !(r > 0 && r <= 100) { return "The air cut height must be between 0 and 100 mm" }
        if let m = minZ, let c = cutBounds, m <= c.min[2] {
            return "The program only goes down to Z \(jsNumber((c.min[2] * 1000).rounded() / 1000)): a limit at Z \(jsNumber(m)) changes nothing"
        }
        return nil
    }
}

public struct RewriteResult: Sendable {
    public var text: String
    /// Source lines whose Z was changed (raised to the limit, or lifted for an air cut).
    public var changedLines: Int
    /// Spindle starts left out.
    public var spindleStartsRemoved: Int
}

/// Apply `mode` to a program. Throws (with a message for the user) when the program does something the rewrite
/// can't follow safely: probing, changing work offsets (G10, G92), relative Z before any absolute Z, or arcs in the
/// XZ/YZ plane that the depth limit would have to cut through.
public func applyRunMode(_ text: String, _ mode: RunMode) throws -> RewriteResult {
    guard mode.rewrites else { return RewriteResult(text: text, changedLines: 0, spindleStartsRemoved: 0) }
    let raise = mode.raiseZ ?? 0
    var absolute = true, inches = false, plane = 0, motion = 0
    /// Where the program means Z to be, and where it really is after the change (mm, work coordinates).
    var progZ: Double?, outZ: Double?
    var changed = 0, removed = 0
    var out: [String] = []
    let lines = splitLines(text)
    out.reserveCapacity(lines.count)

    for (i, raw) in lines.enumerated() {
        let clean = cleanLine(raw)
        guard let first = clean.utf8.first, first != UInt8(ascii: "$"), first != UInt8(ascii: "["),
              var tokens = tokenize(clean) else {
            out.append(raw)
            continue
        }
        let at = "line \(i + 1)"
        var zIndex: Int?
        var nonModal: Double?
        for (k, t) in tokens.enumerated() {
            switch t.letter {
            case "G":
                let g = t.value
                switch g {
                case 0, 1, 2, 3: motion = Int(g)
                case 17: plane = 0
                case 18: plane = 1
                case 19: plane = 2
                case 20: inches = true
                case 21: inches = false
                case 90: absolute = true
                case 91: absolute = false
                case 80: motion = -1
                case 10, 92, 92.1:
                    throw RunModeError("The test run can't follow \(at): it changes the work offsets (G\(jsNumber(g)))")
                case 38.2, 38.3, 38.4, 38.5:
                    throw RunModeError("The test run can't follow \(at): the program probes (G38)")
                case 28, 30, 53, 28.1, 30.1: nonModal = g
                default: break
                }
            case "Z": zIndex = k
            default: break
            }
        }
        var lineChanged = false
        if mode.spindleOff == true {
            let before = tokens.count
            tokens.removeAll { $0.letter == "M" && ($0.value == 3 || $0.value == 4) }
            if tokens.count != before {
                removed += before - tokens.count
                lineChanged = true
            }
        }
        if let zi = zIndex {
            let scale = inches ? 25.4 : 1
            let z = tokens[zi].value * scale
            if nonModal != nil {
                // G53 / G28 / G30 go to machine positions: left as they are, and the program's Z isn't known after.
                progZ = nil
                outZ = nil
            } else if motion >= 0 {
                let target: Double
                if absolute {
                    target = z
                } else {
                    guard let p = progZ else {
                        throw RunModeError("The test run can't follow \(at): a relative Z move (G91) before the program has set Z")
                    }
                    target = p + z
                }
                let limited = mode.minZ.map { max(target, $0) } ?? target
                if plane != 0, motion >= 2, limited != target {
                    throw RunModeError("The depth limit can't follow \(at): an arc in the \(plane == 1 ? "XZ" : "YZ") plane goes below the limit")
                }
                let wanted = limited + raise
                let value: Double
                if absolute {
                    value = wanted / scale
                } else {
                    value = (wanted - (outZ ?? wanted - z)) / scale
                }
                if abs(value - tokens[zi].value) > 1e-9 {
                    tokens[zi].text = trimmed(value, inches ? 5 : 4)
                    tokens[zi].value = value
                    lineChanged = true
                    changed += 1
                }
                progZ = target
                outZ = wanted
            }
        }
        out.append(lineChanged ? tokens.map { "\($0.letter)\($0.text)" }.joined() : raw)
    }
    return RewriteResult(text: out.joined(separator: "\n"), changedLines: changed, spindleStartsRemoved: removed)
}

private struct Token {
    var letter: Character
    var text: String
    var value: Double
}

/// A cleaned line as letter/number words, or nil if it has anything else (left untouched).
private func tokenize(_ clean: String) -> [Token]? {
    let b = Array(clean.utf8)
    var out: [Token] = []
    var i = 0
    while i < b.count {
        let c = b[i]
        guard c >= UInt8(ascii: "A"), c <= UInt8(ascii: "Z"), let (v, end) = scanNumber(b, i + 1) else { return nil }
        out.append(Token(letter: Character(Unicode.Scalar(c)), text: String(decoding: b[(i + 1)..<end], as: UTF8.self), value: v))
        i = end
    }
    return out
}

/// A number with at most `places` decimals and no trailing zeros ("-1.5", "10").
func trimmed(_ v: Double, _ places: Int) -> String {
    var s = fixed(v, places)
    if s.contains(".") {
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
    }
    return s == "-0" ? "0" : s
}

/// Why a program can't be run in a test mode.
public struct RunModeError: Error, LocalizedError, Equatable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}
