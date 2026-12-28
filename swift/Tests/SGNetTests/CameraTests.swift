import Foundation
import SGCore
import SGLibrary
import SGMachine
import Testing

@testable import SGNet

/// A camera that counts: each frame is its number, padded to a real frame's size.
actor FakeCamera: CameraSource {
    var plugged = true
    var problem: String?
    /// Hold `start` up, as macOS's permission question does.
    var asking = false
    private(set) var starts = 0
    private(set) var sent = 0
    private var task: Task<Void, Never>?
    var running: Bool { task != nil }

    func set(plugged: Bool? = nil, problem: String?? = nil, asking: Bool? = nil) {
        if let plugged { self.plugged = plugged }
        if let problem { self.problem = problem }
        if let asking { self.asking = asking }
    }
    func waitsFor() -> String? { asking ? "Click Allow" : nil }
    func find() -> String? { plugged ? "Fake cam" : nil }
    func start(_ onFrame: @escaping @Sendable (Data) -> Void) async throws {
        starts += 1
        while asking { try? await Task.sleep(for: .milliseconds(20)) }
        if let problem { throw MachineError(problem) }
        task = Task {
            while !Task.isCancelled {
                sent += 1
                onFrame(Data("\(sent)|".utf8) + Data(count: 80_000))
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
    }
    func stop() {
        task?.cancel()
        task = nil
    }
}

func frameNumber(_ d: Data) -> Int { Int(String(decoding: d.prefix { $0 != UInt8(ascii: "|") }, as: UTF8.self)) ?? -1 }

/// Reads frames until dropped.
actor Watcher {
    private(set) var frames: [Int] = []
    private var task: Task<Void, Never>?
    func start(_ i: Instance) {
        task = Task { for await f in await i.camera.watch() { frames.append(frameNumber(f)) } }
    }
    func stop() { task?.cancel() }
}

@Suite(.serialized) struct CameraTests {
    /// A linked pair, with the camera on one of them.
    func macs(agent: FakeCamera? = nil, hub: FakeCamera? = nil) async throws -> Macs {
        let m = Macs()
        m.hub = Instance(
            InstanceOptions(name: "Design", role: .hub, host: "127.0.0.1", port: 0, advertise: false, machine: .none, pollMs: 50, linkCode: Macs.pairing, camera: hub, cameraTick: 0.1),
            library: try await m.hubBox.open())
        try await m.hub.start()
        m.agent = Instance(
            InstanceOptions(
                name: "Garage", role: .agent, hubURL: URL(string: "ws://127.0.0.1:\(await m.hub.port!)/link")!, machine: fastSim, pollMs: 50, redialSeconds: 0.2,
                linkCode: Macs.pairing, camera: agent, cameraTick: 0.1), library: try await m.agentBox.open())
        try await m.agent.start()
        #expect(await m.linked())
        return m
    }

    @Test func theHubSeesTheAgentsCameraOnlyWhileWatching() async throws {
        let cam = FakeCamera()
        let m = try await macs(agent: cam)
        #expect(await until { await m.hub.state().camera == CameraStatus(name: "Fake cam", on: "Garage") })
        #expect(await cam.starts == 0) // nobody's watching: the camera stays off
        let w = Watcher()
        await w.start(m.hub)
        #expect(await until { await w.frames.count > 20 })
        let f = await w.frames
        #expect(f == f.sorted())
        await w.stop()
        #expect(await until { await !cam.running })
        #expect(await until { await !m.agent.camera.hasStream })
        // And again.
        let w2 = Watcher()
        await w2.start(m.hub)
        #expect(await until { await w2.frames.count > 5 })
        await m.stop()
        #expect(await until { await !cam.running })
    }

    @Test func theAgentSeesTheHubsCamera() async throws {
        let cam = FakeCamera()
        let m = try await macs(hub: cam)
        let w = Watcher()
        await w.start(m.agent)
        #expect(await until { await w.frames.count > 10 })
        await w.stop()
        #expect(await until { await !cam.running })
        await m.stop()
    }

    @Test func bothMacsCanWatchAtOnce() async throws {
        let cam = FakeCamera()
        let m = try await macs(agent: cam)
        let here = Watcher(), there = Watcher()
        await here.start(m.agent)
        await there.start(m.hub)
        #expect(await until { await here.frames.count > 10 })
        #expect(await until { await there.frames.count > 10 })
        #expect(await cam.starts == 1)
        await there.stop()
        try await Task.sleep(for: .milliseconds(300))
        #expect(await cam.running) // still watched in the garage
        await here.stop()
        #expect(await until { await !cam.running })
        await m.stop()
    }

    @Test func aProblemIsShownOnBothMacsAndClearsItself() async throws {
        let cam = FakeCamera()
        await cam.set(problem: .some("Not allowed"))
        let m = try await macs(agent: cam)
        let w = Watcher()
        await w.start(m.hub)
        #expect(await until { await m.hub.state().camera?.problem == "Not allowed" })
        #expect(await m.agent.state().camera?.problem == "Not allowed")
        await cam.set(problem: .some(nil))
        #expect(await until { await w.frames.count > 5 })
        #expect(await until { await m.hub.state().camera?.problem == nil })
        await w.stop()
        await m.stop()
    }

    @Test func unpluggingAndPluggingInAgain() async throws {
        let cam = FakeCamera()
        let m = try await macs(agent: cam)
        let w = Watcher()
        await w.start(m.hub)
        #expect(await until { await w.frames.count > 5 })
        await cam.set(plugged: false)
        #expect(await until { await m.hub.state().camera == nil })
        #expect(await until { await !cam.running })
        let n = await w.frames.count
        await cam.set(plugged: true)
        #expect(await until(15000) { await w.frames.count > n + 5 })
        await w.stop()
        await m.stop()
    }

    @Test func thePictureComesBackAfterTheLinkDrops() async throws {
        let cam = FakeCamera()
        let m = try await macs(agent: cam)
        let w = Watcher()
        await w.start(m.hub)
        #expect(await until { await w.frames.count > 5 })
        await m.agent.stop()
        #expect(await until { await m.hub.state().camera == nil })
        try await m.startAgentAgain(camera: cam)
        let n = await w.frames.count
        #expect(await until(15000) { await w.frames.count > n + 5 })
        await w.stop()
        await m.stop()
    }

    /// The safety one: with the camera stuck starting (macOS asking for permission), commands still get through.
    @Test func aStuckCameraDoesntHoldUpCommands() async throws {
        let cam = FakeCamera()
        await cam.set(asking: true)
        let m = try await macs(agent: cam)
        try await m.agent.execute(.connect(port: nil), by: "test")
        #expect(await until { if case .peer = await m.hub.owner() { true } else { false } })
        let w = Watcher()
        await w.start(m.hub)
        #expect(await until { await cam.starts == 1 })
        #expect(await until { await m.hub.state().camera?.problem == "Click Allow" })
        let start = Date()
        try await m.hub.execute(.stop, by: "test")
        #expect(Date().timeIntervalSince(start) < 1)
        await cam.set(asking: false)
        #expect(await until { await w.frames.count > 5 })
        #expect(await until { await m.hub.state().camera?.problem == nil })
        await w.stop()
        await m.stop()
    }

    @Test func theCameraNeedsTheToken() async throws {
        let cam = FakeCamera()
        let m = try await macs(hub: cam)
        let task = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(await m.hub.port!)/camera?token=guess")!)
        task.resume()
        await #expect(throws: (any Error).self) { _ = try await task.receive() }
        #expect(await cam.starts == 0)
        await m.stop()
    }
}

extension Macs {
    /// A fresh agent on the same library, as after a restart.
    func startAgentAgain(camera: FakeCamera) async throws {
        await agent.library.close()
        agent = Instance(
            InstanceOptions(
                name: "Garage", role: .agent, hubURL: URL(string: "ws://127.0.0.1:\(await hub.port!)/link")!, machine: fastSim, pollMs: 50, redialSeconds: 0.2,
                linkCode: Macs.pairing, camera: camera, cameraTick: 0.1), library: try await agentBox.open())
        try await agent.start()
    }
}
