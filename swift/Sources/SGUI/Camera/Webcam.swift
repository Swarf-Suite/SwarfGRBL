// The webcam on this Mac, as JPEG frames for CameraRelay: 720p at up to 12 a second, which is plenty for watching a
// cut and light on Wi-Fi. Capture and encoding run at low priority, so they give way to streaming a job.

@preconcurrency import AVFoundation
import AppKit
import CoreImage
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
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let color = CGColorSpace(name: CGColorSpace.sRGB)!

    static let framesPerSecond = 12.0
    static let quality = 0.6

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
        self.onFrame = onFrame
        lastFrame = .invalid
        session = s
        s.startRunning()
        guard s.isRunning else {
            session = nil
            throw CameraError("it didn’t start")
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        let t = sample.presentationTimeStamp
        // A little under the interval, so a 24 or 30 fps camera isn't cut to the next step down.
        if lastFrame.isValid, (t - lastFrame).seconds < 0.9 / Webcam.framesPerSecond { return }
        guard let onFrame, let pixels = sample.imageBuffer else { return }
        lastFrame = t
        var image = CIImage(cvPixelBuffer: pixels)
        // Cameras without 720p give what they have: no wider than 1280.
        if image.extent.width > 1280 { let k = 1280 / image.extent.width; image = image.transformed(by: CGAffineTransform(scaleX: k, y: k)) }
        let quality = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): Webcam.quality]
        if let jpeg = context.jpegRepresentation(of: image, colorSpace: color, options: quality) { onFrame(jpeg) }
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
