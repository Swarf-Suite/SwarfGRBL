import Foundation
import SGCore
import Testing
@testable import SGMachine

@Suite struct RunModeSessionTests {
    @Test func checkModeCollectsEveryErrorAndMovesNothing() async throws {
        let r = try await Rig.make()
        try await r.command(.home)
        try await until { let m = await r.machine; return m.homed == true && m.status == .idle }
        let before = await r.machine.mpos
        // Line 3 has no feed rate (error:22), line 5 isn't G-code (error:1): a check reports both instead of pausing on the first.
        try await r.s.startJob(
            "G21 G90\nG0X10Y10\nG1X20\nG1X30F500\nHELLO\nG1X40\nG0Z5\n",
            .init(fileId: "f1", fileName: "check.nc", mode: RunMode(check: true)))
        try await until { await r.job.status == .done }
        let job = await r.job
        #expect(job.mode?.isCheck == true)
        #expect(job.checkErrors?.map(\.line) == [2, 4])
        #expect(job.checkErrors?.first?.message.contains("error:22") == true)
        // GRBL leaves check mode with a reset: still homed, still where it was, idle.
        try await until { await r.idle() }
        let m = await r.machine
        #expect(m.homed == true)
        #expect(m.mpos == before)
        #expect(m.alarm == nil)
        #expect(r.sim.received.filter { $0 == "$C" }.count == 2)
        await r.done()
    }

    @Test func aCleanCheckPassesAndTheNextJobRunsNormally() async throws {
        let r = try await Rig.make()
        try await r.s.startJob("G21\nG0X5\nG1X10F300\n", .init(fileId: "f1", fileName: "ok.nc", mode: RunMode(check: true)))
        try await until { await r.job.status == .done }
        #expect(await r.job.checkErrors == [])
        try await until { await r.idle() }
        try await r.start("G21\nG0X5\nG1X10F300\n")
        #expect(await r.job.mode == nil)
        try await until { await r.job.status == .done }
        #expect(close(await r.machine.wpos[0], 10))
        await r.done()
    }

    @Test func checkRefusesAResume() async throws {
        let r = try await Rig.make()
        await expectThrows("whole file") {
            try await r.s.startJob("G0X1\nG0X2\n", .init(fileId: "f1", fileName: "a.nc", fromLine: 1, mode: RunMode(check: true)))
        }
        await r.done()
    }

    @Test func tracesTheOutlineAboveTheWorkWithTheSpindleOff() async throws {
        let r = try await Rig.make()
        let b = Bounds(min: Vec3(2, 3, -4), max: Vec3(40, 30, 2))
        try await r.s.traceOutline(b, name: "part.nc", by: nil)
        try await until { await r.idle() }
        let sent = r.sim.received
        #expect(sent.contains("M5"))
        #expect(sent.contains("G0Z5")) // the safe Z (5) is above the program's top (2)
        #expect(sent.contains("G0X2Y3"))
        #expect(sent.contains("G1X40F3000"))
        let w = await r.machine.wpos
        #expect(close(w[0], 2) && close(w[1], 3) && close(w[2], 5))
        await r.done()
    }

    @Test func outlineIsRefusedDuringAJob() async throws {
        let r = try await Rig.make(Rig.sim(speed: 2))
        try await r.start("G21\nG1X50F100\n")
        await expectThrows("already running") {
            try await r.s.traceOutline(Bounds(min: .zero, max: Vec3(1, 1, 1)), name: "a", by: nil)
        }
        try await r.command(.stop)
        await r.done()
    }
}
