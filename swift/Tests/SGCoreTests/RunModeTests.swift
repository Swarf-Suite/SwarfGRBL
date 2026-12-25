import Foundation
import Testing
@testable import SGCore

@Suite struct RunModeTests {
    let program = """
        (T1: 6 mm flat)
        G21 G90
        G0 Z5
        G0 X0 Y0
        M3 S18000
        G1 Z-1 F300
        G1 X10 F1000
        G1 Z-3
        G2 X20 Y0 I5 J0 Z-4
        G0 Z5
        G53 G0 Z-2
        M30
        """

    func lines(_ t: String) -> [String] { splitLines(t) }

    @Test func depthLimitRaisesOnlyTheDeepMoves() throws {
        let r = try applyRunMode(program, RunMode(minZ: -1.5))
        let l = lines(r.text)
        #expect(l.count == lines(program).count)
        #expect(l[0] == "(T1: 6 mm flat)")
        #expect(l[2] == "G0 Z5")
        #expect(l[5] == "G1 Z-1 F300")          // above the limit: untouched
        #expect(l[7] == "G1Z-1.5")
        #expect(l[8] == "G2X20Y0I5J0Z-1.5")     // a helix ends at the limit
        #expect(l[10] == "G53 G0 Z-2")          // machine coordinates: untouched
        #expect(r.changedLines == 2)
        let a = analyzeProgram(r.text)
        #expect(abs(a.cutBounds!.min[2] - -1.5) < 1e-9)
    }

    @Test func airCutLiftsEveryZAndCanLeaveTheSpindleOff() throws {
        let r = try applyRunMode(program, RunMode(raiseZ: 10, spindleOff: true))
        let l = lines(r.text)
        #expect(l[2] == "G0Z15")
        #expect(l[4] == "S18000")
        #expect(l[5] == "G1Z9F300")
        #expect(l[10] == "G53 G0 Z-2")
        #expect(r.spindleStartsRemoved == 1)
        let a = analyzeProgram(r.text)
        #expect(abs(a.cutBounds!.min[2] - 6) < 1e-9)
        #expect(a.usesSpindle == false)
        #expect(spindleOffCut(r.text) != nil)  // why the spindle check is skipped for an air cut
    }

    @Test func relativeMovesFollowTheLimit() throws {
        let t = "G90\nG0Z2\nG91\nG1Z-2\nG1Z-2\nG1Z3\nG90"
        let r = try applyRunMode(t, RunMode(minZ: -1))
        // 2 → 0 (fine), 0 → -2 (limited to -1: -1), -2 → 1 (from -1: +2)
        #expect(lines(r.text) == ["G90", "G0Z2", "G91", "G1Z-2", "G1Z-1", "G1Z2", "G90"])
        let air = try applyRunMode(t, RunMode(raiseZ: 10))
        #expect(lines(air.text) == ["G90", "G0Z12", "G91", "G1Z-2", "G1Z-2", "G1Z3", "G90"])
    }

    @Test func inchProgramsAreLimitedInMillimetres() throws {
        let r = try applyRunMode("G20G90\nG1Z-0.1", RunMode(minZ: -1.27))
        #expect(lines(r.text)[1] == "G1Z-0.05")
    }

    @Test func refusesWhatItCantFollow() {
        #expect(throws: RunModeError.self) { try applyRunMode("G91\nG1Z-1", RunMode(minZ: -1)) }
        #expect(throws: RunModeError.self) { try applyRunMode("G10L20P1Z0\nG1Z-1", RunMode(raiseZ: 10)) }
        #expect(throws: RunModeError.self) { try applyRunMode("G38.2Z-10F50", RunMode(raiseZ: 10)) }
        #expect(throws: RunModeError.self) { try applyRunMode("G18\nG0Z0X0\nG2X10Z-5I5K0", RunMode(minZ: -1)) }
        #expect((try? applyRunMode("G18\nG0Z0X0\nG2X10Z-5I5K0", RunMode(raiseZ: 10))) != nil)
    }

    @Test func boundsAndProblems() {
        let b = Bounds(min: Vec3(0, 0, -6), max: Vec3(10, 10, 5))
        #expect(RunMode(minZ: -2).bounds(b)!.min[2] == -2)
        #expect(RunMode(raiseZ: 10).bounds(b)!.max[2] == 15)
        #expect(RunMode(minZ: -7).problem(cutBounds: b) != nil)
        #expect(RunMode(raiseZ: 0).problem(cutBounds: b) != nil)
        #expect(RunMode(raiseZ: 10, spindleOff: true).problem(cutBounds: b) == nil)
        #expect(RunMode(raiseZ: 10, spindleOff: true).label == "Air cut +10 mm, spindle off")
        #expect(RunMode().isNormal)
    }

    @Test func startCommandsCarryTheMode() throws {
        let m = RunMode(minZ: -1, spindleOff: true)
        for c in [Command.start(fileId: "a", group: nil, fromLine: nil, mode: m), .startNext(zSet: true, mode: m)] {
            let back = try JSONDecoder().decode(Command.self, from: JSONEncoder().encode(c))
            #expect(back == c)
        }
        let old = try JSONDecoder().decode(Command.self, from: Data(#"{"type":"start","fileId":"a"}"#.utf8))
        #expect(old == .start(fileId: "a", group: nil, fromLine: nil))
    }
}
