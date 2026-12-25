// Simulated material removal for the 3D view: the stock as a height field, cut by the bit the program names as it
// follows the toolpath. Only a picture: nothing here decides what is sent to the machine.
//
// SwarfPath's files say how big the stock is and where work zero sits on it, and name the bit. For other files the
// stock is assumed (around the cuts) and the bit can be set by hand.

import Foundation
import simd

// MARK: - What's known about the stock and the bit

public struct StockBox: Equatable, Sendable {
    /// Work coordinates.
    public var bounds: Bounds
    /// The file says so; otherwise it's drawn around the cuts.
    public var stated: Bool
    public init(bounds: Bounds, stated: Bool) {
        self.bounds = bounds
        self.stated = stated
    }

    public func same(as o: StockBox) -> Bool {
        stated == o.stated && simd_length(bounds.min - o.bounds.min) < 0.02 && simd_length(bounds.max - o.bounds.max) < 0.02
    }
}

/// The stock from SwarfPath's header: "Stock: 74.40 x 74.40 x 5.00 mm" and "Work zero [stock space]: X37.20 Y37.20 Z5.00"
/// (where work zero is, from the stock's front-left-bottom corner).
public func statedStock(_ text: String, headerLines: Int = 80) -> Bounds? {
    var size: Vec3?, zero: Vec3?
    let n = #"(-?[0-9]+(?:\.[0-9]+)?)"#
    func three(_ s: String, _ pattern: String) -> Vec3? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        let v = (1...3).compactMap { Range(m.range(at: $0), in: s).flatMap { Double(s[$0]) } }
        return v.count == 3 ? Vec3(v[0], v[1], v[2]) : nil
    }
    for line in text.prefix(20_000).split(whereSeparator: \.isNewline).prefix(headerLines) where line.hasPrefix("(") || line.hasPrefix(";") {
        let s = String(line)
        if size == nil { size = three(s, #"^[(;]\s*Stock:\s*"# + n + #"\s*x\s*"# + n + #"\s*x\s*"# + n + #"\s*mm"#) }
        if zero == nil { zero = three(s, #"^[(;]\s*Work zero \[stock space\]:\s*X"# + n + #"\s*Y"# + n + #"\s*Z"# + n) }
    }
    guard let size, let zero, size.min() > 0 else { return nil }
    return Bounds(min: -zero, max: size - zero)
}

/// Which file of a set this is, from SwarfPath's "(File 2 of 3)": later ones expect the earlier ones' cuts. 1 when it doesn't say.
public func fileInSet(_ text: String) -> Int {
    guard let r = text.prefix(2000).range(of: #"\(File [0-9]+ of [0-9]+\)"#, options: .regularExpression) else { return 1 }
    return Int(text[r].dropFirst(6).prefix { $0.isNumber }) ?? 1
}

/// The stated stock, or a box around the cuts: a bit's width of margin, from the deepest cut up to the material's top.
public func stockBox(_ text: String, _ p: ProgramAnalysis, cutter: Cutter) -> StockBox? {
    if let b = statedStock(text) { return StockBox(bounds: b, stated: true) }
    guard let cut = p.cutBounds else { return nil }
    // With Z zero on the spoilboard (or a header that doesn't say, and nothing cut below 0) the top is as high as the
    // bit moves sideways while cutting.
    var top = 0.0
    if p.zZero == .spoilboard || (p.zZero == nil && cut.min.z >= 0) {
        top = p.segments.reduce(cut.min.z) { z, s in
            s.type == .feed && simd_length(SIMD2(s.to.x - s.from.x, s.to.y - s.from.y)) > 0.01 ? max(z, max(s.from.z, s.to.z)) : z
        }
    }
    let bottom = p.zZero == .spoilboard ? min(0, cut.min.z) : cut.min.z
    guard top - bottom > 0.001 else { return nil }
    let m = max(cutter.diameter, 2)
    return StockBox(bounds: Bounds(min: Vec3(cut.min.x - m, cut.min.y - m, bottom), max: Vec3(cut.max.x + m, cut.max.y + m, top)), stated: false)
}

/// The end of the bit, for the simulation.
public struct Cutter: Equatable, Sendable {
    public enum Shape: String, CaseIterable, Sendable { case flat, ball, vee }
    public var shape: Shape
    /// mm.
    public var diameter: Double
    /// Included angle of a V (degrees).
    public var angle: Double
    /// Not (all) from the file: the size or the V's angle is a guess.
    public var assumed: Bool

    public init(shape: Shape, diameter: Double, angle: Double = 90, assumed: Bool = false) {
        self.shape = shape
        self.diameter = diameter
        self.angle = angle
        self.assumed = assumed
    }

    /// From the bit the header names ("T21: 90 Degree 2 flute V-Bit - dia 6 V-Bit"); a 6 mm flat bit when it names none.
    public init(_ bit: BitInfo?) {
        guard let bit else {
            self.init(shape: .flat, diameter: 6, assumed: true)
            return
        }
        let s = bit.label.lowercased()
        // SwarfPath puts the kind last, after the size; a name of the user's comes first and may say anything.
        let kind = s.range(of: #"(dia|ø|⌀)\s*[0-9.]+"#, options: .regularExpression).map { String(s[$0.upperBound...]) } ?? s
        func has(_ t: String, _ re: String) -> Bool { t.range(of: re, options: .regularExpression) != nil }
        func shape(_ t: String) -> Shape? {
            if has(t, #"\bv[- ]?(bit|carve|groove)|chamfer|drill"#) { return .vee }
            if has(t, #"\bball"#) { return .ball }
            return has(t, #"flat|roughing|bull|end ?mill"#) ? .flat : nil
        }
        let sh = shape(kind) ?? shape(s) ?? .flat
        var angle = has(kind, "drill") ? 118.0 : 90
        var guessed = false
        if sh == .vee {
            if let r = s.range(of: #"[0-9]+(\.[0-9]+)?\s*(°|deg)"#, options: .regularExpression),
               let v = Double(s[r].prefix { $0.isNumber || $0 == "." }), v > 1, v < 180 {
                angle = v
            } else {
                guessed = true
            }
        }
        let d = bit.diameter.flatMap { $0 > 0 ? $0 : nil }
        self.init(shape: sh, diameter: d ?? 6, angle: angle, assumed: guessed || d == nil)
    }

    /// From a program's header: the bit it names, or a SwarfGRBL surfacing program's "Cutter 24 mm, stepover …".
    public init(_ text: String, bit: BitInfo?) {
        if bit == nil, let r = text.prefix(2000).range(of: #"\(Cutter [0-9.]+ mm, stepover"#, options: .regularExpression),
           let d = Double(text[r].dropFirst(8).prefix { $0 != " " }), d > 0 {
            self.init(shape: .flat, diameter: d)
        } else {
            self.init(bit)
        }
    }

    public var label: String {
        "Ø\(jsNumber(diameter)) mm " + (shape == .vee ? "\(jsNumber(angle))° V" : shape.rawValue)
    }

    /// How far the cutting surface is above the tip, `r` mm from the axis.
    func rise(_ r: Double) -> Double {
        let R = diameter / 2
        switch shape {
        case .flat: return 0
        case .ball: return R - max(0, R * R - r * r).squareRoot()
        case .vee: return r / tan(min(179, max(1, angle)) / 2 * .pi / 180)
        }
    }
}

// MARK: - The height field

public struct StockField: Sendable {
    public let bounds: Bounds
    /// Points across and deep, edges included.
    public let width: Int, height: Int
    /// Distance between points.
    public let step: SIMD2<Double>
    /// The material's top at each point, row by row from the front left.
    public private(set) var z: [Float]

    /// About `points` along the longer side: fine enough to show a small bit's cuts, small enough to redraw live.
    public init(_ b: Bounds, points: Int = 900) {
        bounds = b
        let size = b.max - b.min
        let res = max(0.05, max(size.x, size.y) / Double(points))
        width = max(2, Int((size.x / res).rounded(.up)) + 1)
        height = max(2, Int((size.y / res).rounded(.up)) + 1)
        step = SIMD2(size.x / Double(width - 1), size.y / Double(height - 1))
        z = Array(repeating: Float(b.max.z), count: width * height)
    }

    public func at(_ x: Double, _ y: Double) -> Double {
        let i = Int(((x - bounds.min.x) / step.x).rounded()), j = Int(((y - bounds.min.y) / step.y).rounded())
        guard i >= 0, j >= 0, i < width, j < height else { return -.infinity }
        return Double(z[j * width + i])
    }

    /// Cut from `a` to `b` (the bit's tip).
    public mutating func cut(from a: Vec3, to b: Vec3, _ p: CutterProfile) { _ = sweep(from: a, to: b, p, remove: true) }

    /// How deep the bit would go into standing material on the way from `a` to `b`, cutting nothing. Its rim doesn't
    /// count: there it brushes points that only the sampling left standing.
    public mutating func depthInto(from a: Vec3, to b: Vec3, _ p: CutterProfile) -> Double { sweep(from: a, to: b, p, remove: false) }

    private mutating func sweep(from a: Vec3, to b: Vec3, _ p: CutterProfile, remove: Bool) -> Double {
        if a.z >= bounds.max.z && b.z >= bounds.max.z { return 0 }
        let R = p.radius
        // Clip to the stock (plus the bit) first: a long pass off the edge of a small stock costs nothing.
        var t0 = 0.0, t1 = 1.0
        for k in 0..<2 {
            let d = b[k] - a[k], lo = bounds.min[k] - R, hi = bounds.max[k] + R
            if abs(d) < 1e-9 {
                if a[k] < lo || a[k] > hi { return 0 }
            } else {
                let u = (lo - a[k]) / d, v = (hi - a[k]) / d
                t0 = max(t0, min(u, v))
                t1 = min(t1, max(u, v))
            }
        }
        if t0 > t1 { return 0 }
        let len = simd_length(SIMD2(b.x - a.x, b.y - a.y)) * (t1 - t0)
        let res = min(step.x, step.y)
        let n = max(1, Int((len / (R > res * 4 ? res : res * 0.5)).rounded(.up)))
        let W = width, H = height, ox = bounds.min.x, oy = bounds.min.y, sx = step.x, sy = step.y
        let r2max = remove ? p.r2 : min(p.r2, pow(max(res * 0.75, R - res * 1.5), 2)), scale = p.scale
        var deepest: Float = 0
        z.withUnsafeMutableBufferPointer { z in
            p.rise.withUnsafeBufferPointer { rise in
                for s in 0...n {
                    let c = a + (b - a) * (t0 + (t1 - t0) * Double(s) / Double(n))
                    let x0 = max(0, Int(((c.x - R - ox) / sx).rounded(.up))), x1 = min(W - 1, Int(((c.x + R - ox) / sx).rounded(.down)))
                    let y0 = max(0, Int(((c.y - R - oy) / sy).rounded(.up))), y1 = min(H - 1, Int(((c.y + R - oy) / sy).rounded(.down)))
                    if x0 > x1 || y0 > y1 { continue }
                    let tip = Float(c.z)
                    for y in y0...y1 {
                        let dy = oy + Double(y) * sy - c.y
                        for x in x0...x1 {
                            let dx = ox + Double(x) * sx - c.x
                            let r2 = dx * dx + dy * dy
                            if r2 > r2max { continue }
                            let h = tip + rise[Int(r2 * scale)]
                            let i = y * W + x
                            if h < z[i] {
                                if remove { z[i] = h } else { deepest = max(deepest, z[i] - h) }
                            }
                        }
                    }
                }
            }
        }
        return Double(deepest)
    }
}

/// `Cutter.rise` looked up by squared distance from the axis.
public struct CutterProfile: Sendable {
    let radius: Double
    let r2: Double
    let scale: Double
    let rise: [Float]
    public init(_ c: Cutter) {
        let n = 2048
        let radius = max(0.01, c.diameter / 2)
        self.radius = radius
        let r2 = radius * radius
        self.r2 = r2
        scale = Double(n) / r2
        rise = (0...n).map { Float(c.rise((Double($0) / Double(n) * r2).squareRoot())) }
    }
}

// MARK: - Running a program through it

/// Where a simulation is: after `index` whole moves, and `part` of the next.
public struct SimPosition: Comparable, Sendable {
    public var index: Int
    public var part: Double
    public init(index: Int, part: Double = 0) {
        self.index = index
        self.part = part
    }
    public static func < (a: SimPosition, b: SimPosition) -> Bool { (a.index, a.part) < (b.index, b.part) }
}

/// A program's cutting, which can be moved to any point: forwards by cutting on, backwards from a saved copy.
public actor StockSimulation {
    public nonisolated let box: StockBox
    public nonisolated let segments: [Segment]
    /// Time (seconds, as the estimates reckon it) at the end of each move.
    private nonisolated let times: [Double]
    private let profile: CutterProfile
    private let start: StockField
    private var field: StockField
    private var at = SimPosition(index: 0)
    private var saved: [(index: Int, field: StockField)] = []
    private let saveEvery: Int
    private var hits: Set<Int> = []

    /// `base`: the stock as earlier files of the group left it. `mode`: a test run's changed depths.
    public init(segments: [Segment], box: StockBox, cutter: Cutter, base: StockField? = nil, mode: RunMode? = nil, points: Int = 900) {
        self.box = box
        let segs = (mode?.rewrites == true) ? segments.map { s in
            var s = s
            s.from.z = mode!.z(s.from.z)
            s.to.z = mode!.z(s.to.z)
            return s
        } : segments
        self.segments = segs
        var t = 0.0
        times = segs.map { s in
            t += s.feed > 0 ? s.length / s.feed * 60 : 0
            return t
        }
        profile = CutterProfile(cutter)
        start = base ?? StockField(box.bounds, points: points)
        field = start
        saveEvery = max(500, segs.count / 12 + 1)
    }

    public nonisolated var end: SimPosition { SimPosition(index: segments.count) }

    /// The position `fraction` (0…1) of the way through the running time.
    public nonisolated func position(fraction: Double) -> SimPosition {
        guard let total = times.last, total > 0, fraction < 1 else { return end }
        let t = max(0, fraction) * total
        let i = firstIndex { times[$0] > t }
        guard i < segments.count else { return end }
        let before = i > 0 ? times[i - 1] : 0
        return SimPosition(index: i, part: (t - before) / max(1e-9, times[i] - before))
    }

    /// The position once every move up to source line `line` is done.
    public nonisolated func position(throughLine line: Int) -> SimPosition { SimPosition(index: firstIndex { segments[$0].line > line }) }

    /// Where the bit's tip is there.
    public nonisolated func tip(_ p: SimPosition) -> Vec3? {
        if p.index < segments.count { return segments[p.index].from + (segments[p.index].to - segments[p.index].from) * p.part }
        return segments.last?.to
    }

    private nonisolated func firstIndex(_ past: (Int) -> Bool) -> Int {
        var lo = 0, hi = segments.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if past(mid) { hi = mid } else { lo = mid + 1 }
        }
        return lo
    }

    /// The stock at `p`. Nil when the task was cancelled on the way.
    public func seek(_ p: SimPosition) -> StockField? {
        if p < at {
            let from = saved.last { $0.index <= p.index }
            field = from?.field ?? start
            at = SimPosition(index: from?.index ?? 0)
        }
        while at.index < p.index {
            if at.index % 256 == 0, Task.isCancelled { return nil }
            cut(at.index, at.part, 1)
            at = SimPosition(index: at.index + 1)
            if at.index % saveEvery == 0, (saved.last?.index ?? 0) < at.index { saved.append((at.index, field)) }
        }
        if p.part > at.part, p.index < segments.count {
            cut(p.index, at.part, p.part)
            at = p
        }
        return field
    }

    /// Source lines (0-based) of rapid moves that went through material still standing, as far as it's been simulated.
    public func rapidsThroughStock() -> [Int] { hits.sorted() }

    private func cut(_ i: Int, _ from: Double, _ to: Double) {
        let s = segments[i]
        // Straight up out of a cut removes nothing.
        if s.type == .rapid, s.to.z >= s.from.z, s.to.x == s.from.x, s.to.y == s.from.y { return }
        let d = s.to - s.from
        let a = s.from + d * from, b = s.from + d * to
        if s.type == .rapid, field.depthInto(from: a, to: b, profile) > 0.1 { hits.insert(s.line) }
        field.cut(from: a, to: b, profile)
    }
}

extension RunMode {
    /// Where a move to work Z `z` really goes in this test run.
    func z(_ z: Double) -> Double { max(z, minZ ?? -.infinity) + (raiseZ ?? 0) }
}
