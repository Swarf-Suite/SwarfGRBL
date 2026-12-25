import Foundation
import Testing
@testable import SGCore

@Suite struct BitsTests {
    @Test func readsTheBitFromSwarfPathAndFretboardHeaders() throws {
        let swarf = "(SwarfPath 1.2)\n(T1: 6 mm flat — Ø6 Flat end mill)\nG21\nG0 X0\n"
        let a = try #require(bitInfo(swarf))
        #expect(a.label == "T1: 6 mm flat — Ø6 Flat end mill" && a.diameter == 6)

        let fret = "; Fretboard Modeller\n; Cutter: 6.00 mm flat end mill, needs 4.0 mm of cut.\nG21\n"
        let b = try #require(bitInfo(fret))
        #expect(b.label == "6.00 mm flat end mill" && b.diameter == 6)

        // Two tools in one file: no single bit. No header: nothing.
        #expect(bitInfo("(T1: a Ø6)\n(T2: b Ø3)\nG0 X0\n") == nil)
        #expect(bitInfo("G21\nG0 X0\n") == nil)
        // Only comments count, not G-code that happens to look like it.
        #expect(bitInfo("G0 X0\nT1 M6\n") == nil)
    }

    @Test func sameBitIgnoresCaseAndSpacingButNotDiameter() {
        let a = BitInfo(label: "T1: 6 mm  Flat", diameter: 6)
        #expect(a.same(as: BitInfo(label: "t1: 6 mm flat", diameter: 6)))
        #expect(!a.same(as: BitInfo(label: "T1: 6 mm flat", diameter: 3.175)))
        #expect(!a.same(as: BitInfo(label: "T1: 3 mm ball", diameter: 6)))
    }

    private func group(_ a: BitInfo?, _ b: BitInfo?) -> JobState {
        var j = JobState()
        j.status = .toolchange
        j.finishedAt = 1000
        j.zOffsetAtEnd = -40
        j.group = JobGroup(name: "Body", files: [
            GroupFile(id: "1", name: "rough.nc", bit: a, zOffset: -40, zProbedAt: 500),
            GroupFile(id: "2", name: "finish.nc", bit: b),
        ], index: 0)
        return j
    }

    @Test func nextZKnowsWhenTheProbeCarriesOver() {
        let six = BitInfo(label: "T1: 6 mm flat", diameter: 6)
        let three = BitInfo(label: "T1: 3 mm ball", diameter: 3)
        #expect(group(six, six).nextZ(wcoZ: -40, lastProbe: nil) == .sameBit(probedAt: 500))
        #expect(group(six, three).nextZ(wcoZ: -40, lastProbe: nil) == .stale)
        #expect(group(nil, nil).nextZ(wcoZ: -40, lastProbe: nil) == .stale)
        // Z zeroed by hand (the offset moved), or probed since the file finished.
        #expect(group(six, three).nextZ(wcoZ: -41.2, lastProbe: nil) == .reset)
        let probe = ProbeResult(ok: true, message: "", t: 2000)
        #expect(group(six, three).nextZ(wcoZ: -40, lastProbe: probe) == .reset)
        // A probe from before the file ended doesn't count.
        #expect(group(six, three).nextZ(wcoZ: -40, lastProbe: ProbeResult(ok: true, message: "", t: 900)) == .stale)
        // Not waiting for a bit change: nothing to say.
        var running = group(six, six)
        running.status = .running
        #expect(running.nextZ(wcoZ: -40, lastProbe: nil) == nil)
    }

    @Test func newCommandsRoundTrip() throws {
        let enc = JSONEncoder()
        for c: Command in [.startNext(zSet: true), .startNext(zSet: nil), .jogHold(x: 1, y: -1, z: 0, feed: 3000), .jogKeep] {
            #expect(try JSONDecoder().decode(Command.self, from: enc.encode(c)) == c)
        }
        // An older peer's plain startNext still decodes.
        #expect(try JSONDecoder().decode(Command.self, from: Data(#"{"type":"startNext"}"#.utf8)) == .startNext(zSet: nil))
        #expect(Command.jogHold(x: 1, y: 0, z: 0, feed: 1).movesMachine && !Command.jogKeep.movesMachine)
        let m = try JSONDecoder().decode(Macro.self, from: Data(#"{"id":"a","name":"b","gcode":"G0"}"#.utf8))
        #expect(m.pinned == nil)
    }
}
