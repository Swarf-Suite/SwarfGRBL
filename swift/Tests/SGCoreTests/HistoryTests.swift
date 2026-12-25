import Foundation
import Testing
@testable import SGCore

@Suite struct HistoryTests {
    func job(_ status: JobStatus) -> JobState {
        var j = JobState()
        j.status = status
        j.fileId = "f1"
        j.fileName = "pocket.nc"
        j.totalLines = 100
        j.ackedLines = 60
        j.startedAt = 1_000_000
        j.finishedAt = 1_000_000 + 90_000
        j.pausedMs = 30_000
        j.startedBy = "Design"
        return j
    }

    @Test func onlyAnEndedRunMakesARecord() {
        for s: JobStatus in [.idle, .loading, .running, .paused, .stopping] { #expect(jobRecord(job(s), ranOn: "Garage") == nil) }
        var never = job(.done)
        never.startedAt = nil
        #expect(jobRecord(never, ranOn: "Garage") == nil)
    }

    @Test func whatTheRecordSays() throws {
        let done = try #require(jobRecord(job(.done), ranOn: "Garage"))
        #expect(done.outcome == .done)
        #expect(done.seconds == 60) // 90 s less 30 s paused
        #expect(done.endLine == 100)
        #expect(done.ranOn == "Garage" && done.startedBy == "Design")
        #expect(done.mode == nil)
        #expect(!done.unfinished)

        var s = job(.stopped)
        s.resumeLine = 57
        let stopped = try #require(jobRecord(s, ranOn: nil))
        #expect(stopped.outcome == .stopped && stopped.endLine == 57 && stopped.unfinished)
        // The same run gives the same id, so it's recorded once.
        #expect(stopped.id == done.id)

        s.lifted = true
        #expect(jobRecord(s, ranOn: nil)?.outcome == .paused)

        var t = job(.done)
        t.mode = RunMode(minZ: -0.5)
        #expect(jobRecord(t, ranOn: nil)?.mode == RunMode(minZ: -0.5).label)
        t.mode = RunMode(check: true)
        t.checkErrors = [CheckError(line: 3, text: "G5", message: "error:20")]
        let c = try #require(jobRecord(t, ranOn: nil))
        #expect(c.outcome == .checked && c.checkErrors == 1)

        var g = job(.toolchange)
        g.group = JobGroup(name: "Sign", files: [], index: 0)
        #expect(jobRecord(g, ranOn: nil)?.outcome == .done)
        #expect(jobRecord(g, ranOn: nil)?.groupFile == 1)

        let e = jobRecord(job(.error), ranOn: nil)
        #expect(e?.outcome == .failed)
    }

    @Test func recordsSurviveJSON() throws {
        let r = try #require(jobRecord(job(.done), ranOn: "Garage"))
        #expect(try JSONDecoder().decode(JobRecord.self, from: JSONEncoder().encode(r)) == r)
    }
}
