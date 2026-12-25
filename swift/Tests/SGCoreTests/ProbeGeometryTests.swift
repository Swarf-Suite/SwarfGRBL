import Foundation
import SGCore
import Testing

@Suite struct ProbeGeometryTests {
    func block(_ change: (inout ProbeConfig) -> Void = { _ in }) -> ProbeConfig {
        var p = ProbeConfig.defaults
        p.device = .block
        change(&p)
        return p
    }

    @Test func savedSettingsFromBeforeTheBlockKeepThePlate() throws {
        let old = #"{"plateThickness":12.7,"maxTravel":30,"seekFeed":200,"latchFeed":20,"retract":4}"#
        let p = try JSONDecoder().decode(ProbeConfig.self, from: Data(old.utf8))
        #expect(p.device == .plate && p.plateThickness == 12.7 && p.maxTravel == 30 && p.retract == 4)
        #expect(p.block == .manual)
        let partial = #"{"device":"block","block":{"frontThickness":14.98}}"#
        let q = try JSONDecoder().decode(ProbeConfig.self, from: Data(partial.utf8))
        #expect(q.device == .block && q.block.frontThickness == 14.98 && q.block.reverseThickness == 10 && q.seekFeed == 150)
        let back = try JSONDecoder().decode(ProbeConfig.self, from: JSONEncoder().encode(q))
        #expect(back == q)
    }

    @Test func theManualsMeasurementsAreTheDefaults() {
        let b = ProbeBlock.manual
        #expect(b.frontThickness == 15 && b.reverseThickness == 10 && b.xyOffset == 5)
        #expect(b.problem == nil)
    }

    @Test func refusals() {
        let plate = ProbeConfig.defaults
        #expect(ProbeRequest(axes: .z).refusal(plate)?.contains("plate thickness") == true)
        var measured = plate
        measured.plateThickness = 15
        #expect(ProbeRequest(axes: .z).refusal(measured) == nil)
        #expect(ProbeRequest(axes: .x, bitDiameter: 6).refusal(measured)?.contains("only zeroes Z") == true)

        let b = block()
        #expect(ProbeRequest(axes: .z).refusal(b) == nil)
        #expect(ProbeRequest(axes: .z, side: .reverse).refusal(b) == nil)
        for axes in [ProbeAxes.x, .y, .xy, .xyz] {
            #expect(ProbeRequest(axes: axes).refusal(b)?.contains("bit diameter") == true)
            #expect(ProbeRequest(axes: axes, bitDiameter: -1).refusal(b)?.contains("bit diameter") == true)
            #expect(ProbeRequest(axes: axes, bitDiameter: 6.35).refusal(b) == nil)
            #expect(ProbeRequest(axes: axes, side: .reverse, bitDiameter: 6).refusal(b)?.contains("only zeroes Z") == true)
        }
        #expect(ProbeRequest(axes: .x, bitDiameter: 21).refusal(b)?.contains("too wide") == true)
        #expect(ProbeRequest(axes: .z).refusal(block { $0.block.sideDepth = 15 })?.contains("side touch depth") == true)
    }

    @Test(arguments: StockCorner.allCases)
    func sideMovesStartOutsideTheBlockAndHeadBackTowardIt(_ corner: StockCorner) {
        let g = ProbeGeometry(ProbeRequest(axes: .xyz, corner: corner, bitDiameter: 6), block())
        let p0 = Vec3(100, 200, 30)
        let sx = g.sideStart(.X, from: p0)
        let sy = g.sideStart(.Y, from: p0)
        // 10 mm from the dot to the face, plus the bit's radius and 5 mm clear.
        #expect(sx == Vec3(100 + corner.sx * 18, 200, 30))
        #expect(sy == Vec3(100, 200 + corner.sy * 18, 30))
        #expect(g.sideDirection(.X) == -corner.sx && g.sideDirection(.Y) == -corner.sy)
        #expect(g.sideZ(top: 0) == -4)
    }

    @Test func theZeroIsSetFromWhereTheBitEndsUp() {
        let g = ProbeGeometry(ProbeRequest(axes: .xyz, corner: .frontLeft, bitDiameter: 6), block())
        // Touched the X face with the bit's centre at 87, the Y face at 187, the top at 10; ended at (100, 200, 15).
        let zero = g.zeroCommand(contacts: [.X: 87, .Y: 187, .Z: 10], end: Vec3(100, 200, 15))
        // Bit centre at contact is 5 + 3 left of / in front of the stock edge: X -8 at 87, so X 5 at 100.
        #expect(zero == "G10L20P0X5Y5Z20")
        let xOnly = ProbeGeometry(ProbeRequest(axes: .x, corner: .backRight, bitDiameter: 6), block())
        #expect(xOnly.zeroCommand(contacts: [.X: 113, .Z: 10], end: Vec3(100, 200, 15)) == "G10L20P0X-5")
        let reverse = ProbeGeometry(ProbeRequest(axes: .z, side: .reverse), block())
        #expect(reverse.zeroCommand(contacts: [.Z: 10], end: Vec3(0, 0, 15)) == "G10L20P0Z15")
    }

    @Test func theBlockIsTouchedNoFasterThan80() {
        let g = ProbeGeometry(.z, block())
        #expect(g.seekFeed == 80 && g.latchFeed == 25)
        var plate = ProbeConfig.defaults
        plate.plateThickness = 15
        #expect(ProbeGeometry(.z, plate).seekFeed == 150)
    }

    @Test func theProbeCommandRoundTrips() throws {
        let c = Command.probe(request: ProbeRequest(axes: .xy, side: .front, corner: .backLeft, bitDiameter: 3.175))
        let back = try JSONDecoder().decode(Command.self, from: JSONEncoder().encode(c))
        guard case .probe(let r) = back else { Issue.record("decoded as \(back)"); return }
        #expect(r.axes == .xy && r.corner == .backLeft && r.bitDiameter == 3.175)
        #expect(c.movesMachine)
    }
}
