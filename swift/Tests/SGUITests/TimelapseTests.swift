import AVFoundation
import Foundation
import SGCore
import SGLibrary
import SGNet
import Testing

@testable import SGUI

private func job(_ status: JobStatus, file: String = "a", group: String? = nil, lifted: Bool? = nil, started: Double = 1) -> JobState {
    var j = JobState()
    j.status = status
    j.fileId = file
    j.fileName = "\(file).nc"
    j.lifted = lifted
    j.startedAt = started
    j.group = group.map { JobGroup(name: $0, files: [GroupFile(id: "a", name: "a.nc"), GroupFile(id: "b", name: "b.nc")], index: 0) }
    return j
}

@MainActor
private func until(_ ms: Int = 10000, _ cond: @MainActor () async -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(Double(ms) / 1000)
    while Date() < end {
        if await cond() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return await cond()
}

@MainActor @Suite(.serialized) struct TimelapseTests {
    let dir = FileManager.default.temporaryDirectory.appending(path: "sg-timelapse/\(UUID().uuidString)")
    let cam = CameraStatus(name: "Test camera", on: "Design")

    /// A hub with the test picture, and a recorder.
    func rig() async throws -> (Instance, Timelapse, () -> [URL]) {
        let lib = try await Library.open(LibraryOptions(dataDir: dir.appending(path: "data"), root: dir.appending(path: "lib"), settleMs: 0))
        let i = Instance(
            InstanceOptions(name: "Design", role: .hub, host: "127.0.0.1", port: 0, advertise: false, machine: .none, camera: TestCamera(), cameraTick: 0.1), library: lib)
        try await i.start()
        let defaults = UserDefaults(suiteName: "sg-timelapse-\(UUID().uuidString)")!
        let movies = dir.appending(path: "movies")
        let t = Timelapse(folder: movies, defaults: defaults) { _, _ in }
        t.everyJob = true
        t.interval = 0.1
        t.settleSeconds = 0.3
        return (i, t, { ((try? FileManager.default.contentsOfDirectory(at: movies, includingPropertiesForKeys: nil)) ?? []).sorted { $0.path < $1.path } })
    }

    @Test func phases() {
        #expect(timelapsePhase(job(.running)) == .record)
        for s in [JobStatus.loading, .paused, .stopping, .toolchange] { #expect(timelapsePhase(job(s)) == .hold) }
        for s in [JobStatus.idle, .done, .error, .stopped] { #expect(timelapsePhase(job(s)) == .finish) }
        #expect(timelapsePhase(job(.stopped, lifted: true)) == .hold)
    }

    @Test func automaticIntervalMakesAboutThirtySeconds() {
        #expect(timelapseInterval(choice: 0, estSeconds: 3600) == 4)
        #expect(timelapseInterval(choice: 0, estSeconds: 60) == 0.5)
        #expect(timelapseInterval(choice: 0, estSeconds: 100_000) == 30)
        #expect(timelapseInterval(choice: 0, estSeconds: nil) == 2)
        #expect(timelapseInterval(choice: 5, estSeconds: 3600) == 5)
    }

    @Test func namesNeverOverwrite() {
        let folder = URL(filePath: "/m"), d = Date(timeIntervalSince1970: 0)
        let first = timelapseURL(in: folder, job: "top/side.nc", at: d) { _ in false }
        #expect(first.lastPathComponent.hasSuffix(" top-side.mov"))
        let second = timelapseURL(in: folder, job: "top/side.nc", at: d) { $0 == first }
        #expect(second.lastPathComponent.hasSuffix(" top-side 2.mov"))
    }

    @Test func aGroupMakesOneVideoWithoutItsPauses() async throws {
        let (i, t, movies) = try await rig()
        t.follow(job(.running, group: "Body"), camera: cam, relay: i.camera)
        #expect(await until { t.frames >= 5 })
        t.follow(job(.toolchange, group: "Body"), camera: cam, relay: i.camera)
        try await Task.sleep(for: .milliseconds(200))
        let held = t.frames
        try await Task.sleep(for: .milliseconds(400))
        #expect(t.frames == held && t.recording && t.holding)
        t.follow(job(.running, file: "b", group: "Body", started: 2), camera: cam, relay: i.camera)
        #expect(await until { t.frames >= held + 5 })
        t.follow(job(.done, file: "b", group: "Body", started: 2), camera: cam, relay: i.camera)
        #expect(await until { !t.recording })
        let files = movies()
        #expect(files.count == 1)
        let track = try #require(try await AVURLAsset(url: files[0]).loadTracks(withMediaType: .video).first)
        let size = try await track.load(.naturalSize), range = try await track.load(.timeRange)
        #expect(size == CGSize(width: 1280, height: 720))
        #expect(abs(range.duration.seconds - Double(t.frames) / 30) < 0.05)
        await i.stop()
    }

    @Test func aPauseCarriesOnButAStopEndsIt() async throws {
        let (i, t, movies) = try await rig()
        t.follow(job(.running), camera: cam, relay: i.camera)
        #expect(await until { t.frames >= 3 })
        // Pause: stopped first, then Z is raised.
        t.follow(job(.stopped), camera: cam, relay: i.camera)
        t.follow(job(.stopped, lifted: true), camera: cam, relay: i.camera)
        try await Task.sleep(for: .milliseconds(600))
        #expect(t.recording && t.holding)
        t.follow(job(.running, started: 2), camera: cam, relay: i.camera)
        #expect(!t.holding)
        t.follow(job(.stopped, started: 2), camera: cam, relay: i.camera)
        #expect(await until { !t.recording })
        #expect(movies().count == 1)
        await i.stop()
    }

    @Test func stoppingByHandDoesntStartAgainForTheSameJob() async throws {
        let (i, t, movies) = try await rig()
        t.follow(job(.running), camera: cam, relay: i.camera)
        #expect(await until { t.frames >= 3 })
        t.stopByHand(job(.running))
        #expect(await until { !t.recording })
        t.follow(job(.running), camera: cam, relay: i.camera)
        #expect(!t.recording)
        t.follow(job(.running, started: 9), camera: cam, relay: i.camera)
        #expect(t.recording)
        await t.stop()
        #expect(movies().count >= 1)
        await i.stop()
    }

    @Test func offByDefaultAndNotWithoutACamera() async throws {
        let (i, t, movies) = try await rig()
        t.follow(job(.running), camera: nil, relay: i.camera)
        #expect(!t.recording)
        t.everyJob = false
        t.follow(job(.running), camera: cam, relay: i.camera)
        #expect(!t.recording && movies().isEmpty)
        // By hand it runs whatever the job does.
        t.start(i.camera)
        t.follow(job(.done), camera: cam, relay: i.camera)
        #expect(await until { t.frames >= 3 })
        await t.stop()
        #expect(movies().count == 1)
        await i.stop()
    }
}
