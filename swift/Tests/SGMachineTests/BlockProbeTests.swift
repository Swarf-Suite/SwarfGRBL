import Foundation
import SGCore
import Testing

@testable import SGMachine

/// Probing with the FoxAlien XYZ block, front side up on a stock corner. The simulated bit starts at machine
/// (0, 0, 0), over the block's dot; the block's top is at machine Z -20.
@Suite(.serialized) struct BlockProbeTests {
    static let top = -20.0
    let block = ProbeBlock.manual

    func config(_ change: (inout ProbeConfig) -> Void = { _ in }) -> MachineConfig {
        var c = MachineConfig.defaults
        c.probe.device = .block
        change(&c.probe)
        return c
    }

    /// The block hooked over `corner`, placed so its dot is under the bit.
    func box(_ corner: StockCorner, bit: Double) -> ProbeBox {
        let xFace = corner.sx * block.dotX // the outer X face, from the dot
        let yFace = corner.sy * block.dotY
        let size = 50.0
        return ProbeBox(
            minX: corner.sx < 0 ? xFace : xFace - size, maxX: corner.sx < 0 ? xFace + size : xFace,
            minY: corner.sy < 0 ? yFace : yFace - size, maxY: corner.sy < 0 ? yFace + size : yFace,
            topZ: BlockProbeTests.top, bitRadius: bit / 2)
    }

    func rig(_ corner: StockCorner = .frontLeft, bit: Double = 6, config: MachineConfig? = nil) async throws -> Rig {
        try await Rig.make(
            Rig.sim(speed: 100) { $0.probeSurfaceZ = nil; $0.probeBox = box(corner, bit: bit) },
            config: config ?? self.config(), waitForSettings: false)
    }

    /// Wait for the reported work offset to reach `want` (GRBL reports WCO only every few status reports).
    func settled(_ r: Rig, _ want: Vec3, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try await until(3000, "work offset \(want)", sourceLocation: sourceLocation) {
            let m = await r.machine
            let w = m.wco
            return close(w[0], want[0], 3) && close(w[1], want[1], 3) && close(w[2], want[2], 3) && m.status == .idle
        }
    }

    @Test(arguments: StockCorner.allCases)
    func zeroesXYZOnEachCorner(_ corner: StockCorner) async throws {
        let r = try await rig(corner)
        try await r.command(.probe(request: ProbeRequest(axes: .xyz, side: .front, corner: corner, bitDiameter: 6)))
        try await until { await r.idle() }
        let want = Vec3(corner.sx * (block.dotX - block.xyOffset), corner.sy * (block.dotY - block.xyOffset), BlockProbeTests.top - 15)
        try await settled(r, want)
        let m = await r.machine
        // The stock edges sit 5 mm inside the block's outer faces; the stock surface 15 mm below its top.
        // Back over the dot, lifted by the retract.
        #expect(close(m.mpos[0], 0, 3) && close(m.mpos[1], 0, 3) && close(m.mpos[2], BlockProbeTests.top + 5, 3))
        #expect(m.lastProbe?.ok == true && m.lastProbe?.axes == .xyz)
        #expect(m.lastProbe.map { close($0.contactX ?? 99, corner.sx * (block.dotX + 3), 3) } == true)
        #expect(m.probing == false)
        // Two touches on each axis, never faster than the block's 80 mm/min.
        let probes = r.sim.received.filter { $0.hasPrefix("G38.2") }
        #expect(probes.count == 6)
        #expect(probes.allSatisfy { $0.hasSuffix("F80") || $0.hasSuffix("F25") })
        #expect(r.sim.received.filter { $0.hasPrefix("G10L20") }.count == 1)
        await r.done()
    }

    @Test func xOnlyLeavesYAndZAlone() async throws {
        let r = try await rig()
        let before = await r.machine.wco
        try await r.command(.probe(request: ProbeRequest(axes: .x, corner: .frontLeft, bitDiameter: 6)))
        try await settled(r, Vec3(-5, before[1], before[2]))
        #expect(!r.sim.received.contains { $0.hasPrefix("G38.2Y") })
        await r.done()
    }

    @Test func zOnlyFrontAndReverseUseEachThickness() async throws {
        let r = try await rig()
        try await r.command(.probe(request: ProbeRequest(axes: .z, side: .reverse)))
        let before = await r.machine.wco
        try await settled(r, Vec3(before[0], before[1], BlockProbeTests.top - 10))
        try await r.command(.mdi(line: "G53G0Z0"))
        try await until { let m = await r.machine; return close(m.mpos[2], 0, 3) && m.status == .idle }
        try await r.command(.probeZ) // the plain Z command: the block front side up
        try await settled(r, Vec3(before[0], before[1], BlockProbeTests.top - 15))
        await r.done()
    }

    @Test func refusesXOrYWithoutTheBitDiameter() async throws {
        let r = try await rig()
        await expectThrows("bit diameter") { try await r.command(.probe(request: ProbeRequest(axes: .xy))) }
        await expectThrows("bit diameter") { try await r.command(.probe(request: ProbeRequest(axes: .y, bitDiameter: 0))) }
        await expectThrows("too wide") { try await r.command(.probe(request: ProbeRequest(axes: .x, bitDiameter: 30))) }
        await expectThrows("only zeroes Z") {
            try await r.command(.probe(request: ProbeRequest(axes: .xyz, side: .reverse, bitDiameter: 6)))
        }
        #expect(!r.sim.received.contains { $0.hasPrefix("G38") })
        await r.done()
    }

    @Test func thePlateOnlyZeroesZ() async throws {
        var c = MachineConfig.defaults
        c.probe.plateThickness = 15
        let r = try await rig(config: c)
        await expectThrows("only zeroes Z") { try await r.command(.probe(request: ProbeRequest(axes: .xyz, bitDiameter: 6))) }
        #expect(!r.sim.received.contains { $0.hasPrefix("G38") })
        await r.done()
    }

    @Test func stopsWhenTheBitTouchesTheBlockComingDownAndChangesNoOffsets() async throws {
        // The dot is set 3 mm from the face but is really 10: coming down beside the block lands on its top.
        let r = try await rig(config: config { $0.block.dotX = 3 })
        let before = await r.machine.wco
        await expectThrows("touched something coming down") {
            try await r.command(.probe(request: ProbeRequest(axes: .xyz, bitDiameter: 6)))
        }
        let m = await r.machine
        #expect(m.wco == before)
        #expect(m.lastProbe?.ok == false && m.probing == false)
        #expect(!r.sim.received.contains { $0.hasPrefix("G10") })
        await r.done()
    }

    @Test func reportsAMissedSideAndChangesNoOffsets() async throws {
        let r = try await rig(config: config { $0.block.dotX = 30 })
        let before = await r.machine.wco
        await expectThrows("No contact with the block's X face") {
            try await r.command(.probe(request: ProbeRequest(axes: .xyz, bitDiameter: 6)))
        }
        let m = await r.machine
        #expect(m.status == .alarm)
        #expect(m.wco == before)
        #expect(!r.sim.received.contains { $0.hasPrefix("G10") })
        await r.done()
    }

    @Test func refusesWhileTheSpindleRuns() async throws {
        let r = try await rig()
        try await r.command(.mdi(line: "M3S1000"))
        try await until { await r.machine.accessories?.contains("S") == true }
        await expectThrows("spindle is running") { try await r.command(.probe(request: ProbeRequest(axes: .z))) }
        await r.done()
    }
}
