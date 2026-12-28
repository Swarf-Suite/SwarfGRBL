// The webcam view of the machine: live on the Mac the camera is plugged into, and sent to the other Mac.
//
// The picture never touches the instance link, so it can't hold up a Stop or a held jog behind it. It has a
// WebSocket of its own, /camera on the hub, which the agent dials (as it does /link) whichever Mac has the
// camera. The paired link sets it up:
//
//   camera(info)              this Mac's camera, sent once paired and whenever it changes
//   cameraWatch               agent to hub: I'm watching, open a stream
//   cameraOpen(token, from)   hub to agent: dial /camera?token=…; `from` sends the picture
//
// A token works once, and only the paired link carries it, so nobody else on the network can ask for the
// picture. Frames are JPEGs. The viewer acknowledges each one and at most `cameraWindow` are unacknowledged, so
// on slow Wi-Fi frames are dropped rather than queued: the picture gets jerky, not late.
//
// The camera is only on while somebody is watching, on either Mac.

import Foundation
import HummingbirdWSClient
import HummingbirdWebSocket
import Logging
import NIOCore

/// A camera on this Mac. `find` is asked every few seconds, so it can be plugged in or out at any time.
public protocol CameraSource: Sendable {
    /// The name of the camera to use, or nil when it isn't plugged in.
    func find() async -> String?
    /// Start capturing: JPEG frames until `stop`. Throws with a user-facing message.
    func start(_ onFrame: @escaping @Sendable (Data) -> Void) async throws
    func stop() async
    /// What `start` will wait for somebody to do on this Mac (answer macOS's permission question), if anything.
    func waitsFor() async -> String?
}

extension CameraSource {
    public func waitsFor() async -> String? { nil }
}

/// A Mac's camera, as told to the other Mac.
public struct CameraInfo: Codable, Sendable, Equatable {
    public var name: String
    /// Why there's no picture (no permission, in use).
    public var problem: String?
    public init(name: String, problem: String? = nil) {
        self.name = name
        self.problem = problem
    }
}

/// The camera a window can show.
public struct CameraStatus: Codable, Sendable, Equatable {
    public var name: String
    /// The Mac it's plugged into.
    public var on: String
    public var problem: String?
    public init(name: String, on: String, problem: String? = nil) {
        self.name = name
        self.on = on
        self.problem = problem
    }
}

/// Frames sent but not yet acknowledged, at most.
let cameraWindow = 2
/// The biggest frame taken from the other Mac.
let cameraMaxFrame = 4 << 20

public actor CameraRelay {
    private let role: Role
    private let macName: String
    private let source: (any CameraSource)?
    private let tick: Double
    private var onChange: (@Sendable () -> Void)?

    /// This Mac's camera, while it's plugged in.
    private var here: CameraInfo?
    private enum Capture { case off, busy, on }
    private var capture = Capture.off
    private var lastCaptured = Date.distantPast

    private var peerName: String?
    private var peerCamera: CameraInfo?
    private var send: (@Sendable (LinkMessage) -> Void)?
    /// Agent: the hub's /camera.
    private var dialURL: URL?

    /// Windows watching on this Mac.
    private var viewers: [UUID: AsyncStream<Data>.Continuation] = [:]
    /// The stream sending this Mac's picture to the other one: where its frames go.
    private var outgoing: (id: UUID, frames: AsyncStream<Data>.Continuation)?
    private var stream: CameraStream?
    /// A stream asked for but not up yet (asked again if it doesn't come).
    private var askedAt: Date?
    /// Hub: the token of the stream the agent was told to open.
    private var expected: (token: String, from: Role)?
    private var ticker: Task<Void, Never>?

    init(role: Role, name: String, source: (any CameraSource)?, tick: Double) {
        self.role = role
        macName = name
        self.source = source
        self.tick = tick
    }

    // MARK: Lifecycle

    func start(onChange: @escaping @Sendable () -> Void) {
        self.onChange = onChange
        ticker = Task { [weak self, tick] in
            while !Task.isCancelled {
                await self?.look()
                try? await Task.sleep(for: .seconds(tick))
            }
        }
    }

    func stop() async {
        ticker?.cancel()
        ticker = nil
        unlinked()
        for c in viewers.values { c.finish() }
        viewers = [:]
        onChange = nil
        await update()
    }

    // MARK: What a window sees

    public func status() -> CameraStatus? {
        if let here { return CameraStatus(name: here.name, on: macName, problem: here.problem) }
        if let peerCamera, let peerName { return CameraStatus(name: peerCamera.name, on: peerName, problem: peerCamera.problem) }
        return nil
    }

    /// JPEG frames from whichever Mac has the camera, for as long as they're read. Only the newest waits.
    public func watch() -> AsyncStream<Data> {
        let (frames, c) = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        viewers[id] = c
        c.onTermination = { [weak self] _ in Task { await self?.unwatch(id) } }
        Task { await update() }
        return frames
    }

    private func unwatch(_ id: UUID) async {
        viewers[id] = nil
        await update()
    }

    // MARK: The camera on this Mac

    /// Look for the camera, and put right whatever has changed.
    private func look() async {
        if let source {
            let name = await source.find()
            if name != here?.name {
                here = name.map { CameraInfo(name: $0) }
                if name == nil, capture == .on { await stopCapture() }
                tellAbout()
            } else if capture == .on, Date().timeIntervalSince(lastCaptured) > max(6, tick * 2) {
                // It went quiet (another app took it, a USB hiccup): start it afresh.
                await stopCapture()
            }
        }
        await update()
    }

    private func update() async {
        let wanted = here != nil && (!viewers.isEmpty || outgoing != nil)
        if wanted, capture == .off, let source {
            capture = .busy
            // Say so on both Macs: the question is on this one's screen, and whoever is watching may be at the other.
            if let waiting = await source.waitsFor(), here != nil {
                here?.problem = waiting
                tellAbout()
            }
            var problem: String?
            do {
                try await source.start { [weak self] jpeg in Task { await self?.captured(jpeg) } }
                lastCaptured = Date()
                capture = .on
            } catch {
                problem = error.localizedDescription
                capture = .off
            }
            if here != nil, here?.problem != problem {
                here?.problem = problem
                tellAbout()
            }
            // Nobody may be watching any more.
            if capture == .on, here == nil || (viewers.isEmpty && outgoing == nil) { await stopCapture() }
        } else if !wanted, capture == .on {
            await stopCapture()
        }
        updateStream()
    }

    private func stopCapture() async {
        capture = .busy
        await source?.stop()
        capture = .off
    }

    private func captured(_ jpeg: Data) {
        lastCaptured = Date()
        for c in viewers.values { c.yield(jpeg) }
        outgoing?.frames.yield(jpeg)
    }

    private func tellAbout() {
        send?(.camera(here))
        onChange?()
    }

    // MARK: The other Mac

    func linked(peer: String, dial: URL?, send: @escaping @Sendable (LinkMessage) -> Void) {
        unlinked()
        peerName = peer
        dialURL = dial
        self.send = send
        send(.camera(here))
    }

    func unlinked() {
        send = nil
        peerName = nil
        peerCamera = nil
        dialURL = nil
        expected = nil
        askedAt = nil
        stream?.close()
    }

    /// Doesn't wait for the camera: the link's messages are handled one at a time, and a Stop may be behind this one.
    func peerHas(_ info: CameraInfo?) {
        peerCamera = info
        onChange?()
        Task { await update() }
    }

    /// Ask for the other Mac's picture while it's being watched here, and close it when it isn't.
    private func updateStream() {
        let wanted = here == nil && peerCamera != nil && !viewers.isEmpty && send != nil
        if wanted {
            guard stream == nil, askedAt.map({ Date().timeIntervalSince($0) > 5 }) ?? true else { return }
            askedAt = Date()
            if role == .hub { open(from: .agent) } else { send?(.cameraWatch) }
        } else {
            askedAt = nil
            if expected?.from != role { expected = nil }
            if let stream, !stream.sending { stream.close() }
        }
    }

    /// Hub: the agent is watching.
    func peerWatches() {
        if role == .hub, here != nil { open(from: .hub) }
    }

    private func open(from: Role) {
        let token = UUID().uuidString + UUID().uuidString // random, and safe in a URL
        expected = (token, from)
        send?(.cameraOpen(token: token, from: from))
    }

    /// Agent: the hub is ready for a stream.
    func dial(token: String, from: Role) {
        guard role == .agent, let url = dialURL?.appending(queryItems: [URLQueryItem(name: "token", value: token)]), from == .hub || here != nil else { return }
        Task {
            _ = try? await WebSocketClient.connect(
                url: url.absoluteString, configuration: WebSocketClientConfiguration(maxFrameSize: cameraMaxFrame), logger: Logger(label: "swarfgrbl.camera")
            ) { inbound, outbound, _ in
                await self.run(CameraStream(sending: from == .agent), inbound: inbound, outbound: outbound)
            }
        }
    }

    /// Hub: whether to accept a /camera with this token. Anything uninvited is refused before it's a WebSocket.
    func admits(_ token: String?) -> Bool { token != nil && token == expected?.token }

    /// Hub: the agent opened /camera. The token is used up.
    func accepted(_ token: String?, inbound: WebSocketInboundStream, outbound: WebSocketOutboundWriter) async {
        guard admits(token), let want = expected else {
            try? await outbound.close(.policyViolation, reason: nil)
            return
        }
        expected = nil
        await run(CameraStream(sending: want.from == .hub), inbound: inbound, outbound: outbound)
    }

    private func run(_ s: CameraStream, inbound: WebSocketInboundStream, outbound: WebSocketOutboundWriter) async {
        // The link may have gone, or the watching ended, while this one was opening.
        guard send != nil, s.sending || !viewers.isEmpty else {
            try? await outbound.close(.normalClosure, reason: nil)
            return
        }
        stream?.close()
        stream = s
        askedAt = nil
        if s.sending {
            let (frames, c) = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .bufferingNewest(1))
            outgoing = (s.id, c)
            Task { await self.update() }
            await s.sendFrames(frames, inbound: inbound, outbound: outbound)
        } else {
            await s.receiveFrames(inbound: inbound, outbound: outbound) { [weak self] in await self?.received($0) }
        }
        if outgoing?.id == s.id { outgoing = nil }
        if stream?.id == s.id { stream = nil }
        // A stream that dropped while it's still watched is asked for again at the next look.
        await updateAfterStream()
    }

    private func updateAfterStream() async {
        if !viewers.isEmpty { askedAt = Date().addingTimeInterval(-4) }
        await update()
    }

    private func received(_ jpeg: Data) {
        for c in viewers.values { c.yield(jpeg) }
    }

    // For tests.
    var isCapturing: Bool { capture == .on }
    var hasStream: Bool { stream != nil }
}

/// One /camera WebSocket, on either end.
final class CameraStream: Sendable {
    let id = UUID()
    /// This Mac's picture goes out on it (otherwise the other Mac's comes in).
    let sending: Bool
    private let closing: AsyncStream<Void>
    private let closer: AsyncStream<Void>.Continuation

    init(sending: Bool) {
        self.sending = sending
        (closing, closer) = AsyncStream.makeStream(of: Void.self)
    }

    func close() { closer.finish() }

    /// Send frames, no more than `cameraWindow` ahead of the viewer. `frames` keeps only the newest.
    func sendFrames(_ frames: AsyncStream<Data>, inbound: WebSocketInboundStream, outbound: WebSocketOutboundWriter) async {
        let (credits, credit) = AsyncStream.makeStream(of: Void.self)
        for _ in 0..<cameraWindow { credit.yield() }
        await untilFirstEnds(outbound) { group in
            group.addTask {
                var next = frames.makeAsyncIterator()
                for await _ in credits {
                    guard let jpeg = await next.next() else { return }
                    do { try await outbound.write(.binary(ByteBuffer(bytes: jpeg))) } catch { return }
                }
            }
            group.addTask {
                do {
                    for try await _ in inbound.messages(maxSize: 1024) { credit.yield() }
                } catch {}
            }
        }
    }

    func receiveFrames(
        inbound: WebSocketInboundStream, outbound: WebSocketOutboundWriter, _ onFrame: @escaping @Sendable (Data) async -> Void
    ) async {
        await untilFirstEnds(outbound) { group in
            group.addTask {
                do {
                    for try await m in inbound.messages(maxSize: cameraMaxFrame) {
                        guard case .binary(let b) = m else { continue }
                        await onFrame(Data(buffer: b))
                        try await outbound.write(.text("ok"))
                    }
                } catch {}
            }
        }
    }

    /// Run the tasks until one ends or the stream is closed.
    private func untilFirstEnds(_ outbound: WebSocketOutboundWriter, _ add: (inout TaskGroup<Void>) -> Void) async {
        await withTaskGroup(of: Void.self) { group in
            add(&group)
            group.addTask { [closing] in for await _ in closing {} }
            await group.next()
            try? await outbound.close(.normalClosure, reason: nil)
            group.cancelAll()
        }
    }
}
