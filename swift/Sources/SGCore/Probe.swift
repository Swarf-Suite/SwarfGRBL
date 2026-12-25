// Probing with a touch plate or the FoxAlien XYZ block: what to probe, the block's measurements, and the
// geometry that turns a contact into a work zero. Pure: MachineSession does the moves.
//
// The XYZ block is 50 x 50 mm. Its top is bare aluminium with a dot near one corner; underneath, two
// adjacent edges carry 5 mm lips that hook over a corner of the stock. Front side up it sits on the stock
// with the lips against two stock edges (Z about 15 mm, X and Y from its outer faces, 5 mm outside the
// stock edges). Reverse side up it lies flat with the lips pointing up (Z about 10 mm), lined up with
// nothing, so it can only set Z. Black anodised faces don't conduct: only bare aluminium closes the circuit.

import Foundation

/// What is on the stock: the plain Z plate, or the FoxAlien XYZ block.
public enum ProbeDevice: String, Codable, Sendable, CaseIterable {
    case plate, block
}

/// Which axes a probe cycle zeroes.
public enum ProbeAxes: String, Codable, Sendable, CaseIterable {
    case z, x, y, xy, xyz

    public var setsZ: Bool { self == .z || self == .xyz }
    public var setsX: Bool { self == .x || self == .xy || self == .xyz }
    public var setsY: Bool { self == .y || self == .xy || self == .xyz }
    /// Zeroes X or Y, so it needs the bit diameter.
    public var setsXY: Bool { setsX || setsY }

    public var label: String {
        switch self {
        case .z: "Z"
        case .x: "X"
        case .y: "Y"
        case .xy: "X and Y"
        case .xyz: "X, Y and Z"
        }
    }
}

/// Which way up the block is.
public enum BlockSide: String, Codable, Sendable, CaseIterable {
    /// Aluminium top with the dot up, lips hooked over a stock corner.
    case front
    /// Lips up, lying flat anywhere on the stock: Z only, for stock thinner than the lips.
    case reverse
}

/// The stock corner the block is hooked over, seen from the front of the machine (X+ right, Y+ away from you).
public enum StockCorner: String, Codable, Sendable, CaseIterable {
    case frontLeft, frontRight, backLeft, backRight

    /// Which way the block's X face sits from the stock: -1 to the left (X−), +1 to the right.
    public var sx: Double { self == .frontLeft || self == .backLeft ? -1 : 1 }
    /// Which way the block's Y face sits from the stock: -1 to the front (Y−), +1 to the back.
    public var sy: Double { self == .frontLeft || self == .frontRight ? -1 : 1 }

    public var label: String {
        switch self {
        case .frontLeft: "Front left"
        case .frontRight: "Front right"
        case .backLeft: "Back left"
        case .backRight: "Back right"
        }
    }
}

/// The XYZ block's measurements, mm. The defaults are the manual's nominal values (and, for the ones the
/// manual doesn't give, estimates from its drawings): measure the block with calipers and enter what it is.
public struct ProbeBlock: Codable, Equatable, Sendable {
    /// Front side up: the top face (where the dot is) down to the face resting on the stock. Manual: ≈15.
    public var frontThickness: Double
    /// Reverse side up: the face the bit touches down to the face resting on the stock. Manual: ≈10.
    public var reverseThickness: Double
    /// The lip width: an outer side face to the lip's inner face, which rests against the stock edge. Manual: 5.
    public var xyOffset: Double
    /// How far the lips hang below the stock surface. Front side up needs stock at least this thick.
    public var lipDepth: Double
    /// From the dot's centre to the outer side face over the stock's X edge (the face the bit touches for X).
    public var dotX: Double
    /// From the dot's centre to the outer side face over the stock's Y edge.
    public var dotY: Double
    /// How far below the top face the bit touches the sides. It must land on bare aluminium, above the black lips.
    public var sideDepth: Double

    public static let manual = ProbeBlock(
        frontThickness: 15, reverseThickness: 10, xyOffset: 5, lipDepth: 5, dotX: 10, dotY: 10, sideDepth: 4)

    public init(
        frontThickness: Double, reverseThickness: Double, xyOffset: Double, lipDepth: Double, dotX: Double, dotY: Double,
        sideDepth: Double
    ) {
        self.frontThickness = frontThickness
        self.reverseThickness = reverseThickness
        self.xyOffset = xyOffset
        self.lipDepth = lipDepth
        self.dotX = dotX
        self.dotY = dotY
        self.sideDepth = sideDepth
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ProbeBlock.manual
        frontThickness = try c.decodeIfPresent(Double.self, forKey: .frontThickness) ?? d.frontThickness
        reverseThickness = try c.decodeIfPresent(Double.self, forKey: .reverseThickness) ?? d.reverseThickness
        xyOffset = try c.decodeIfPresent(Double.self, forKey: .xyOffset) ?? d.xyOffset
        lipDepth = try c.decodeIfPresent(Double.self, forKey: .lipDepth) ?? d.lipDepth
        dotX = try c.decodeIfPresent(Double.self, forKey: .dotX) ?? d.dotX
        dotY = try c.decodeIfPresent(Double.self, forKey: .dotY) ?? d.dotY
        sideDepth = try c.decodeIfPresent(Double.self, forKey: .sideDepth) ?? d.sideDepth
    }

    public func thickness(_ side: BlockSide) -> Double { side == .front ? frontThickness : reverseThickness }

    /// Why these measurements can't be used (nil: they can).
    public var problem: String? {
        if !(frontThickness > 0) || !(reverseThickness > 0) { return "Enter the block's front and reverse thickness in Settings" }
        if !(xyOffset >= 0) || !(dotX > 0) || !(dotY > 0) { return "Enter the block's XY offset and dot position in Settings" }
        if !(sideDepth > 0) || sideDepth >= frontThickness {
            return "The side touch depth must be more than 0 and less than the front thickness (\(jsNumber(frontThickness)) mm)"
        }
        return nil
    }
}

/// One probe cycle, as asked for from the probe dialog.
public struct ProbeRequest: Codable, Equatable, Sendable {
    public var axes: ProbeAxes
    /// The block only.
    public var side: BlockSide
    /// The block only: the stock corner it's hooked over.
    public var corner: StockCorner
    /// Cutting diameter of the bit (or the gauge pin) in the collet, mm. Required to zero X or Y, and never
    /// remembered: the dialog asks for it every time.
    public var bitDiameter: Double?

    public init(axes: ProbeAxes, side: BlockSide = .front, corner: StockCorner = .frontLeft, bitDiameter: Double? = nil) {
        self.axes = axes
        self.side = side
        self.corner = corner
        self.bitDiameter = bitDiameter
    }

    /// Z with whatever device is set up (the `probeZ` command, and the plate).
    public static let z = ProbeRequest(axes: .z)

    /// The largest bit diameter accepted for X/Y: the bit must sit on the dot without overhanging the side faces.
    public static func maxBitDiameter(_ b: ProbeBlock) -> Double { min(25, 2 * min(b.dotX, b.dotY)) }

    /// Why this probe can't run with these settings (nil: it can).
    public func refusal(_ p: ProbeConfig) -> String? {
        switch p.device {
        case .plate:
            if axes != .z { return "The Z plate only zeroes Z. Choose the XYZ block in Settings to zero X or Y" }
            if !(p.plateThickness > 0) { return "Measure the touch plate and enter the plate thickness in Settings first" }
        case .block:
            if let why = p.block.problem { return why }
            if side == .reverse && axes != .z { return "Reverse side up, the block only zeroes Z. Turn it front side up on a corner for X or Y" }
            if axes.setsXY {
                guard let d = bitDiameter, d > 0 else { return "Enter the bit diameter to zero X or Y" }
                let most = ProbeRequest.maxBitDiameter(p.block)
                if d > most { return "A \(jsNumber(d)) mm bit is too wide for the block (at most \(jsNumber(most)) mm)" }
            }
        }
        return nil
    }
}

/// The moves and zeroes of a block or plate probe cycle, in work coordinates of the offset in force when it
/// starts (MachineSession leaves the offset alone until every touch has succeeded, then sets all axes at once).
public struct ProbeGeometry: Sendable {
    public let request: ProbeRequest
    public let config: ProbeConfig
    /// Gap between the bit's edge and the side face before a side touch, mm.
    public static let sideClearance = 5.0
    /// How far past where the face should be a side touch searches before giving up, mm.
    public static let sideSearch = 5.0
    /// How far to back off between the fast and slow touch, mm.
    public static let backoff = 2.0
    /// The manual's limit for touching the block, mm/min.
    public static let blockMaxFeed = 80.0

    public init(_ request: ProbeRequest, _ config: ProbeConfig) {
        self.request = request
        self.config = config
    }

    var block: ProbeBlock { config.block }
    var radius: Double { (request.bitDiameter ?? 0) / 2 }

    /// The fast touch's feed: the block's limit applies to it.
    public var seekFeed: Double { config.device == .block ? min(config.seekFeed, ProbeGeometry.blockMaxFeed) : config.seekFeed }
    public var latchFeed: Double { config.device == .block ? min(config.latchFeed, ProbeGeometry.blockMaxFeed) : config.latchFeed }

    /// Height of the touched surface above the stock surface.
    public var thickness: Double { config.device == .plate ? config.plateThickness : block.thickness(request.side) }

    /// Where the bit starts a side touch, from the start position `p0` (the bit over the dot).
    public func sideStart(_ axis: Axis, from p0: Vec3) -> Vec3 {
        var p = p0
        switch axis {
        case .X: p.x += request.corner.sx * (block.dotX + radius + ProbeGeometry.sideClearance)
        case .Y: p.y += request.corner.sy * (block.dotY + radius + ProbeGeometry.sideClearance)
        case .Z: break
        }
        return p
    }

    /// Direction a side touch moves (toward the block): the opposite of the side the face is on.
    public func sideDirection(_ axis: Axis) -> Double { axis == .X ? -request.corner.sx : -request.corner.sy }

    /// Distance a side touch searches from `sideStart` before GRBL gives up with ALARM:5.
    public var sideTravel: Double { ProbeGeometry.sideClearance + ProbeGeometry.sideSearch }

    /// Work Z of the bit's tip for a side touch, given the block top's work Z.
    public func sideZ(top: Double) -> Double { top - block.sideDepth }

    /// The work coordinate the bit's centre (X, Y) or tip (Z) has at its contact point, once zeroed.
    /// Z: the touched surface is `thickness` above the stock. X/Y: the face is `xyOffset` outside the stock edge,
    /// and the bit's centre a radius further out.
    public func zeroAtContact(_ axis: Axis) -> Double {
        switch axis {
        case .Z: thickness
        case .X: request.corner.sx * (block.xyOffset + radius)
        case .Y: request.corner.sy * (block.xyOffset + radius)
        }
    }

    /// The `G10 L20 P0` that zeroes the probed axes with the bit at `end`, given each axis's contact (in the
    /// starting work coordinates). Only axes the request sets are included.
    public func zeroCommand(contacts: [Axis: Double], end: Vec3) -> String? {
        var words = ""
        for (i, axis) in [Axis.X, .Y, .Z].enumerated() {
            guard let c = contacts[axis] else { continue }
            let set = axis == .X ? request.axes.setsX : axis == .Y ? request.axes.setsY : request.axes.setsZ
            guard set else { continue }
            words += "\(axis.rawValue)\(probeNumber(zeroAtContact(axis) + end[i] - c))"
        }
        return words.isEmpty ? nil : "G10L20P0" + words
    }
}

/// A G-code number to 3 decimals, without trailing zeros.
public func probeNumber(_ v: Double) -> String {
    let r = (v * 1000).rounded() / 1000
    return jsNumber(r == 0 ? 0 : r)
}
