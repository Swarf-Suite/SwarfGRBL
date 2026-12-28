// The webcam on this Mac, as JPEG frames for CameraRelay: 720p at about 10 a second, which is plenty for watching a
// cut and light on Wi-Fi. The camera itself is set to that rate where it can be: macOS runs its video-call effects
// (person and gesture detection) on every frame a camera delivers, used or not, and an app can't turn them off. Capture and encoding run at low priority, so they give way to streaming a job.

@preconcurrency import AVFoundation
import AppKit
import VideoToolbox
import SGNet

struct CameraError: LocalizedError {
    let errorDescription: String?
    init(_ s: String) { errorDescription = s }
}

/// Which camera this Mac shows: the setup's `camera`.
enum CameraChoice {
    static let off = ""

    /// The camera for a setup, or nil for none. Left on automatic, only the Mac with the machine shows one, so
    /// the design Mac's own webcam is never taken for the view of the machine.
    static func source(_ choice: String?, machine: MachineKind) -> (any CameraSource)? {
        if AppSetup.devHome != nil, ProcessInfo.processInfo.environment["SG_CAMERA"] == "test" { return machine == .none ? nil : TestCamera() }
        if choice == off || (choice == nil && machine == .none) { return nil }
        return Webcam(name: choice)
    }

    /// The cameras to choose from, by name.
    static func names() -> [String] { Webcam.devices().map(\.localizedName) }
}

final class Webcam: NSObject, CameraSource, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    /// The camera chosen by name (a USB camera's id changes with its port); nil takes the first external one.
    private let wanted: String?
    private let queue = DispatchQueue(label: "swarfgrbl.camera", qos: .utility)
    // Used on `queue` only.
    private var session: AVCaptureSession?
    private var onFrame: (@Sendable (Data) -> Void)?
    private var lastFrame = CMTime.invalid
    private var encoder: JPEGEncoder?

    static let framesPerSecond = 10.0

    init(name: String?) { wanted = name }

    static func devices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.external, .builtInWideAngleCamera], mediaType: .video, position: .unspecified)
            .devices.filter { !$0.isContinuityCamera && !$0.isSuspended }
    }

    private func device() -> AVCaptureDevice? {
        let all = Webcam.devices()
        if let wanted { return all.first { $0.localizedName == wanted } }
        return all.first { $0.deviceType == .external }
    }

    func find() async -> String? { device()?.localizedName }

    func waitsFor() async -> String? {
        AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined ? "macOS is asking to use the camera. Click Allow on that Mac" : nil
    }

    func start(_ onFrame: @escaping @Sendable (Data) -> Void) async throws {
        // Without the reason in Info.plist (`swift run`), macOS ends a process that asks for the camera.
        guard Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil else {
            throw CameraError("The camera needs the installed app (scripts/build-app.sh)")
        }
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined { _ = await AVCaptureDevice.requestAccess(for: .video) }
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            throw CameraError("SwarfGRBL isn’t allowed to use the camera. Turn it on in System Settings ▸ Privacy & Security ▸ Camera")
        }
        guard let device = device() else { throw CameraError("The camera isn’t plugged in") }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    try self.open(device, onFrame)
                    c.resume()
                } catch {
                    c.resume(throwing: CameraError("Couldn’t start the camera: \(error.localizedDescription)"))
                }
            }
        }
    }

    func stop() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            queue.async {
                self.session?.stopRunning()
                self.session = nil
                self.encoder = nil
                self.onFrame = nil
                c.resume()
            }
        }
    }

    private func open(_ device: AVCaptureDevice, _ onFrame: @escaping @Sendable (Data) -> Void) throws {
        let s = AVCaptureSession()
        s.beginConfiguration()
        let input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureVideoDataOutput()
        guard s.canAddInput(input), s.canAddOutput(output) else { throw CameraError("it can’t be used for video") }
        s.addInput(input)
        s.sessionPreset = s.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .high
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        s.addOutput(output)
        s.commitConfiguration()
        slowDown(device)
        self.onFrame = onFrame
        lastFrame = .invalid
        session = s
        s.startRunning()
        guard s.isRunning else {
            session = nil
            throw CameraError("it didn’t start")
        }
    }

    /// Run the camera at the slowest rate that's fast enough. One that can't be set just runs at its own.
    private func slowDown(_ device: AVCaptureDevice) {
        guard let rate = Webcam.rate(device.activeFormat.videoSupportedFrameRateRanges.map { ($0.minFrameRate, $0.maxFrameRate) }) else { return }
        // A fixed rate has to be given exactly as the camera states it.
        let exact = device.activeFormat.videoSupportedFrameRateRanges.first { $0.maxFrameRate == rate }?.minFrameDuration
        guard (try? device.lockForConfiguration()) != nil else { return }
        let d = exact ?? CMTime(value: 1, timescale: CMTimeScale(rate))
        device.activeVideoMinFrameDuration = d
        device.activeVideoMaxFrameDuration = d
        device.unlockForConfiguration()
    }

    /// The lowest rate of at least `framesPerSecond` in a camera's ranges.
    static func rate(_ ranges: [(min: Double, max: Double)]) -> Double? {
        ranges.filter { $0.max >= framesPerSecond }.map { max($0.min, framesPerSecond) }.min()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        let t = sample.presentationTimeStamp
        // For a camera that won't slow down: 30 a second becomes 15, and 10 or 15 pass untouched.
        if lastFrame.isValid, (t - lastFrame).seconds < 0.6 / Webcam.framesPerSecond { return }
        guard let onFrame, let pixels = sample.imageBuffer else { return }
        lastFrame = t
        let w = CVPixelBufferGetWidth(pixels), h = CVPixelBufferGetHeight(pixels)
        if encoder?.width != w || encoder?.height != h { encoder = JPEGEncoder(width: w, height: h) }
        if let jpeg = encoder?.encode(pixels) { onFrame(jpeg) }
    }
}

/// JPEGs straight from the camera's own pixels with VideoToolbox: about a fifth of the CPU of going through Core Image.
/// For one queue at a time.
final class JPEGEncoder {
    let width: Int, height: Int
    private let session: VTCompressionSession
    private var count: Int64 = 0

    init?(width: Int, height: Int, quality: Double = 0.45) {
        var s: VTCompressionSession?
        VTCompressionSessionCreate(
            allocator: nil, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_JPEG, encoderSpecification: nil, imageBufferAttributes: nil,
            compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &s)
        guard let s else { return nil }
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_Quality, value: quality as CFNumber)
        (session, self.width, self.height) = (s, width, height)
    }

    deinit { VTCompressionSessionInvalidate(session) }

    func encode(_ pixels: CVPixelBuffer) -> Data? {
        count += 1
        nonisolated(unsafe) var jpeg: Data?
        VTCompressionSessionEncodeFrame(
            session, imageBuffer: pixels, presentationTimeStamp: CMTime(value: count, timescale: 30), duration: .invalid, frameProperties: nil, infoFlagsOut: nil
        ) { status, _, sample in
            if status == noErr, let b = sample?.dataBuffer { jpeg = try? b.dataBytes() }
        }
        // Waits for the handler above.
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        return jpeg
    }
}

/// Development only (SG_HOME and SG_CAMERA=test): a clock, for trying the view and the link without a camera.
final class TestCamera: CameraSource, @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?

    func find() async -> String? { "Test camera" }

    func start(_ onFrame: @escaping @Sendable (Data) -> Void) async throws {
        let t = Task.detached {
            while !Task.isCancelled {
                if let jpeg = TestCamera.frame(Date()) { onFrame(jpeg) }
                try? await Task.sleep(for: .milliseconds(83))
            }
        }
        lock.withLock { task = t }
    }

    func stop() async {
        lock.withLock {
            task?.cancel()
            task = nil
        }
    }

    static func frame(_ now: Date) -> Data? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1280, pixelsHigh: 720, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0), let g = NSGraphicsContext(bitmapImageRep: rep)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = g
        NSColor(red: 0.12, green: 0.2, blue: 0.28, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 1280, height: 720).fill()
        let t = now.timeIntervalSince1970
        NSColor.orange.setFill()
        NSRect(x: t.truncatingRemainder(dividingBy: 4) / 4 * 1200, y: 90, width: 80, height: 80).fill()
        let text = now.formatted(.dateTime.hour().minute().second().secondFraction(.fractional(2)))
        (text as NSString).draw(at: NSPoint(x: 260, y: 300), withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 110, weight: .medium), .foregroundColor: NSColor.white])
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.6])
    }
}
