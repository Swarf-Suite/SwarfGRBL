import Foundation
import SGCore
import Testing
@testable import SGMachine

@Suite struct LineNumberTests {
    @Test func numbersLinesAndReplacesTheFilesOwn() {
        #expect(numberedLine("G1X10", 3) == "N3G1X10")
        #expect(numberedLine("N100G1X10", 3) == "N3G1X10")
        #expect(numberedLine("N100", 3) == "")
        #expect(numberedLine("$H", 3) == "$H")
        #expect(numberedLine("%", 3) == "%")
        #expect(numberedLine("G1X10", maxLineNumber + 1) == "G1X10")
        #expect(numberedLine("N5G1X10", maxLineNumber + 1) == "G1X10")
        // Never pushes a long line past GRBL's 80-character buffer.
        let long = "G1X" + String(repeating: "1", count: 72)
        #expect(numberedLine(long, 1234567) == long)
        #expect(numberedLine("N9" + long, 1234567) == long)
    }

    /// 20 moves of 10 mm each: the cutter between X 10(k-1) and 10k is on line k.
    private let program = "G21G90G0X0Y0Z0\n" + (1...20).map { "G1X\($0 * 10)F600" }.joined(separator: "\n") + "\n"

    @Test func usesLnForTheExactLineWhenTheFirmwareHasIt() async throws {
        let r = try await Rig.make(Rig.sim(speed: 8) { $0.lineNumbers = true })
        try await r.start(program)
        try await until { abs(await r.machine.wpos[0]) < 1 }
        try await until { (await r.machine.wpos[0]) > 45 }
        try await r.command(.hold)
        try await until { await r.machine.status == .hold }
        try await wait(100)
        let x = await r.machine.wpos[0]
        #expect(await r.job.cuttingLine == Int((x / 10).rounded(.up)))
        #expect(r.sim.received.contains("N2G1X10F600"))
        #expect(r.sim.received.contains("N1G21G90G0X0Y0Z0"))
        try await r.command(.stop)
        await r.done()
    }

    @Test func leavesLinesAloneWithoutIt() async throws {
        let r = try await Rig.make(Rig.sim(speed: 8))
        try await r.start("N10" + program)
        try await until { abs(await r.machine.wpos[0]) < 1 }
        try await until { (await r.machine.wpos[0]) > 25 }
        #expect(r.sim.received.contains("G1X10F600"))
        #expect(r.sim.received.contains("N10G21G90G0X0Y0Z0"))
        #expect(!r.sim.received.contains { $0.hasPrefix("N2") })
        try await r.command(.stop)
        await r.done()
    }

    @Test func aResumeNumbersFromItsPlaceInTheFile() async throws {
        let r = try await Rig.make(Rig.sim(speed: 50) { $0.lineNumbers = true })
        try await r.start(program, from: 10)
        try await until { await r.job.status == .done }
        #expect(r.sim.received.contains("N11G1X100F600"))
        #expect(!r.sim.received.contains("N2G1X10F600"))
        await r.done()
    }
}
