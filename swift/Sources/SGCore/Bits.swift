// Which bit a program uses, read from the plain words in its header, and whether a group's Z zero still holds for
// the next file. Files of a group that use the same bit share its Z probe: the bit isn't touched between them, so the
// work Z the first one ran with is right for the next. A different (or unknown) bit needs Z set again: the new bit
// sits at another height in the collet, and running on the old bit's Z cuts that much too deep or in the air.

import Foundation

public struct BitInfo: Codable, Equatable, Sendable {
    /// As the header says it, e.g. "T1: 6 mm flat — Ø6 Flat end mill" or "6.00 mm flat end mill".
    public var label: String
    /// mm, when the header gives it.
    public var diameter: Double?

    public init(label: String, diameter: Double? = nil) {
        self.label = label
        self.diameter = diameter
    }

    /// The same bit: the same words (ignoring case and spacing), and the same diameter when both give one.
    public func same(as other: BitInfo) -> Bool {
        if let a = diameter, let b = other.diameter, abs(a - b) > 0.0005 { return false }
        return Self.key(label) == Self.key(other.label)
    }

    private static func key(_ s: String) -> String {
        s.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}

/// The bit a program's header names, if it names exactly one. Reads the comment lines near the top:
/// - SwarfPath: one "T1: <name> — Ø6 <kind>" line per tool (a file with several tools names no single bit);
/// - Fretboard Modeller and others: "Cutter: 6.00 mm flat end mill, …", "Bit: …", "Tool: …".
public func bitInfo(_ text: String, headerLines: Int = 80) -> BitInfo? {
    var tools: [BitInfo] = []
    var loose: BitInfo?
    for raw in splitLines(text).prefix(headerLines) {
        let line = raw.trimmingCharacters(in: .whitespaces)
        guard line.hasPrefix(";") || line.hasPrefix("(") else { continue }
        var body = line.dropFirst().trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("("), body.hasSuffix(")") { body = String(body.dropLast()).trimmingCharacters(in: .whitespaces) }
        if body.range(of: #"^T[0-9]+\s*:"#, options: .regularExpression) != nil {
            tools.append(BitInfo(label: body, diameter: diameterIn(body)))
            continue
        }
        if loose == nil, let r = body.range(of: #"^(cutter|bit|tool|end ?mill)\s*:\s*"#, options: [.regularExpression, .caseInsensitive]) {
            // Up to the end of the first clause: "6.00 mm flat end mill, needs 4.0 mm of cut." → "6.00 mm flat end mill".
            var rest = String(body[r.upperBound...])
            if let end = rest.range(of: #"(,|\.)(\s|$)"#, options: .regularExpression) { rest = String(rest[..<end.lowerBound]) }
            rest = rest.trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { loose = BitInfo(label: rest, diameter: diameterIn(rest)) }
        }
    }
    if tools.count == 1 { return tools[0] }
    if tools.count > 1 { return nil }
    return loose
}

/// "Ø6", "Ø 6.35", "6.00 mm", "D=6", "1/4 in" is left alone (nil).
private func diameterIn(_ s: String) -> Double? {
    for pattern in [#"(?:Ø|⌀|dia(?:meter)?\.?|D\s*=)\s*([0-9]+(?:\.[0-9]+)?)"#, #"([0-9]+(?:\.[0-9]+)?)\s*mm"#] {
        guard let r = s.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { continue }
        let m = String(s[r])
        if let n = m.range(of: #"[0-9]+(?:\.[0-9]+)?"#, options: .regularExpression), let v = Double(m[n]) { return v }
    }
    return nil
}

/// Where the next file of a group waiting for a bit change stands on Z.
public enum NextZ: Equatable, Sendable {
    /// Same bit as the file that just ran: its Z zero still holds (`probedAt`: when that Z was probed, if it was).
    case sameBit(probedAt: Double?)
    /// Z has been set again since the last file finished: probed, or zeroed some other way.
    case reset
    /// Another bit (or one the files don't name) and work Z is the old bit's.
    case stale
}

extension JobState {
    /// For a group waiting for its next file: whether Z is right for it. `wcoZ` is the machine's work Z offset now.
    public func nextZ(wcoZ: Double, lastProbe: ProbeResult?) -> NextZ? {
        guard status == .toolchange, let g = group, g.index + 1 < g.files.count else { return nil }
        let done = g.files[g.index]
        let next = g.files[g.index + 1]
        let probedSince = lastProbe.map { $0.ok && ($0.axes?.setsZ ?? true) && $0.t > (finishedAt ?? .infinity) } ?? false
        let moved = zOffsetAtEnd.map { abs(wcoZ - $0) > 0.0005 } ?? false
        if probedSince || moved { return .reset }
        if let a = done.bit, let b = next.bit, a.same(as: b) { return .sameBit(probedAt: done.zProbedAt) }
        return .stale
    }
}
