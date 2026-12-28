// Time-lapse videos of the machine, made on the hub from the webcam picture (whichever Mac has the camera): one frame
// every so often, played back at 30 a second. Started by hand, or with every job. A job's video leaves out the time it
// spends paused or waiting for a bit change, and a group makes one video.
//
// It only watches: it never touches the job, and a recording that fails leaves the job alone.

import AVFoundation
import AppKit
import CoreImage
import Observation
import SGCore
import SGMachine
import SGNet

/// What a job's video does at this point of the job.
enum TimelapsePhase: Equatable {
    case record
    /// Keep the video open, without taking frames.
    case hold
    case finish
}

func timelapsePhase(_ job: JobState) -> TimelapsePhase {
    if job.mode?.isCheck == true { return .finish } // nothing moves
    switch job.status {
    case .running: return .record
    case .loading, .paused, .stopping, .toolchange: return .hold
    case .stopped: return job.lifted == true ? .hold : .finish // Pause: Resume carries on
    case .idle, .done, .error: return .finish
    }
}

/// Seconds between frames. `choice` 0 is automatic: a job comes out at about 30 seconds of video.
func timelapseInterval(choice: Double, estSeconds: Double?) -> Double {
    if choice > 0 { return choice }
    guard let estSeconds, estSeconds > 0 else { return 2 }
    return min(30, max(0.5, estSeconds / (30 * Double(TimelapseWriter.fps))))
}

/// "2026-12-28 19.04 body-pocket.mov"; a number is added if it's taken.
func timelapseURL(in folder: URL, job: String?, at: Date, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd HH.mm"
    let name = (job.map { ($0 as NSString).deletingPathExtension } ?? "Time-lapse")
        .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
    let base = "\(f.string(from: at)) \(name)"
    var url = folder.appending(path: base + ".mov"), n = 2
    while exists(url) {
        url = folder.appending(path: "\(base) \(n).mov")
        n += 1
    }
    return url
}

/// Writes JPEGs as an H.264 movie. The file is playable up to the last ten seconds or so of video even if the app
/// is cut off (movie fragments).
actor TimelapseWriter {
    static let fps: Int32 = 30
    let url: URL
    private(set) var frames = 0
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private let context = CIContext()

    init(url: URL) { self.url = url }

    func add(_ jpeg: Data) async throws {
        guard let image = CIImage(data: jpeg) else { return }
        if writer == nil { try open(image.extent.size) }
        guard let writer, let input, let adaptor, let pool = adaptor.pixelBufferPool else { throw CameraError("the video couldn’t be written") }
        for _ in 0..<100 where !input.isReadyForMoreMediaData { try? await Task.sleep(for: .milliseconds(10)) }
        guard input.isReadyForMoreMediaData else { return } // the disk is behind: skip this one
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        guard let buffer else { return }
        let w = CGFloat(CVPixelBufferGetWidth(buffer)), h = CGFloat(CVPixelBufferGetHeight(buffer))
        // Another camera plugged in half way may have another shape: stretch it rather than lose the video.
        context.render(image.transformed(by: CGAffineTransform(scaleX: w / image.extent.width, y: h / image.extent.height)), to: buffer)
        guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frames), timescale: TimelapseWriter.fps)) else {
            throw writer.error ?? CameraError("the video couldn’t be written")
        }
        frames += 1
    }

    private func open(_ size: CGSize) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let w = Int(size.width) / 2 * 2, h = Int(size.height) / 2 * 2 // H.264 needs even sizes
        let writer = try AVAssetWriter(url: url, fileType: .mov)
        writer.movieFragmentInterval = CMTime(value: 10, timescale: 1)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 10_000_000],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
        ])
        guard writer.canAdd(input) else { throw CameraError("this Mac can’t encode the video") }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CameraError("the video couldn’t be written") }
        writer.startSession(atSourceTime: .zero)
        (self.writer, self.input, self.adaptor) = (writer, input, adaptor)
    }

    /// Close the file. Returns how many frames it has (none: no file was made).
    func finish() async throws -> Int {
        guard let writer, let input else { return 0 }
        self.writer = nil
        guard writer.status == .writing else { throw writer.error ?? CameraError("the video couldn’t be written") }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: Int64(frames), timescale: TimelapseWriter.fps))
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CameraError("the video couldn’t be finished") }
        return frames
    }
}

@MainActor @Observable
final class Timelapse {
    /// Record each job (hub only).
    var everyJob: Bool { didSet { defaults.set(everyJob, forKey: "swarfgrbl.timelapse.everyJob") } }
    /// Seconds between frames; 0 is automatic.
    var interval: Double { didSet { defaults.set(interval, forKey: "swarfgrbl.timelapse.interval") } }
    static let intervals: [Double] = [0, 0.5, 1, 2, 5, 10, 30]

    private(set) var recording = false
    /// Recording, but the job is paused or waiting for a bit change.
    private(set) var holding = false
    private(set) var frames = 0

    /// Videos, in the library folder (set when the library opens).
    @ObservationIgnored var folder: URL
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let say: (Toast.Level, String) -> Void
    @ObservationIgnored private var writer: TimelapseWriter?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// The job being filmed: its file and group. Nil for a recording started by hand, which runs until it's stopped.
    @ObservationIgnored private var job: (file: String?, group: String?)?
    /// The run (its start time) stopped by hand or by a failure, so it isn't started again.
    @ObservationIgnored private var declined: Double?
    @ObservationIgnored private var ending: Task<Void, Never>?
    /// A stop may be a Pause that hasn't raised Z yet: wait this long before ending the video.
    @ObservationIgnored var settleSeconds = 10.0

    init(folder: URL = .moviesDirectory, defaults: UserDefaults = AppSetup.store, say: @escaping (Toast.Level, String) -> Void) {
        self.folder = folder
        self.defaults = defaults
        self.say = say
        everyJob = defaults.bool(forKey: "swarfgrbl.timelapse.everyJob")
        interval = defaults.double(forKey: "swarfgrbl.timelapse.interval")
    }

    /// Follow the job (at every change of state).
    func follow(_ j: JobState, camera: CameraStatus?, relay: CameraRelay) {
        startedAt = j.startedAt
        let phase = timelapsePhase(j)
        if recording, let filming = job {
            let same = filming.file == j.fileId || (filming.group != nil && filming.group == j.group?.name)
            if phase != .finish, same {
                ending?.cancel()
                ending = nil
                holding = phase == .hold
                return
            }
            holding = true
            if phase == .record {
                // Another job: this video is done, and the new one starts when it's closed.
                Task {
                    await stop()
                    follow(j, camera: camera, relay: relay)
                }
            } else if ending == nil {
                let wait = j.status == .stopped ? settleSeconds : 0
                ending = Task {
                    try? await Task.sleep(for: .seconds(wait))
                    if !Task.isCancelled { await stop() }
                }
            }
        } else if !recording, everyJob, phase == .record, camera != nil, j.startedAt != declined {
            start(relay, name: j.group?.name ?? j.fileName, every: timelapseInterval(choice: interval, estSeconds: jobSeconds(j)), job: (j.fileId, j.group?.name))
        }
    }

    /// Start by hand.
    func start(_ relay: CameraRelay) {
        guard !recording else { return }
        start(relay, name: nil, every: timelapseInterval(choice: interval, estSeconds: nil), job: nil)
        say(.info, "Recording a time-lapse")
    }

    /// Stop by hand: this job isn't recorded again.
    func stopByHand(_ j: JobState?) {
        if job != nil { declined = j?.startedAt }
        Task { await stop() }
    }

    private func jobSeconds(_ j: JobState) -> Double? { j.totalSeconds.map { max(0, $0 - (j.startSeconds ?? 0)) } ?? j.estSeconds }

    private func start(_ relay: CameraRelay, name: String?, every: Double, job: (file: String?, group: String?)?) {
        let w = TimelapseWriter(url: timelapseURL(in: folder, job: name, at: Date()))
        writer = w
        self.job = job
        recording = true
        holding = false
        frames = 0
        task = Task { [weak self] in
            var next = ContinuousClock.now
            for await jpeg in await relay.watch() {
                guard let self, !Task.isCancelled else { return }
                let now = ContinuousClock.now
                if self.holding || now < next { continue }
                // Keep to the beat, but don't rush to catch up after a gap.
                next = max(next + .seconds(every), now + .seconds(every / 2))
                do {
                    try await w.add(jpeg)
                    self.frames = await w.frames
                } catch {
                    self.declined = self.job == nil ? nil : self.startedAt
                    self.say(.error, "The time-lapse stopped: \(error.localizedDescription)")
                    Task { await self.stop() }
                    return
                }
            }
        }
    }

    /// The start of the run being followed, for `declined`.
    @ObservationIgnored var startedAt: Double?

    /// End the recording and close its file.
    func stop() async {
        guard recording, let w = writer else { return }
        writer = nil
        task?.cancel()
        await task?.value
        task = nil
        ending = nil
        do {
            let n = try await w.finish()
            say(n > 0 ? .info : .warn, n > 0 ? "Time-lapse saved in \(w.url.deletingLastPathComponent().lastPathComponent): \(w.url.lastPathComponent)" : "No time-lapse: the camera gave no picture")
        } catch {
            say(.error, "The time-lapse couldn’t be saved: \(error.localizedDescription)")
        }
        job = nil
        holding = false
        recording = false
    }

    func reveal() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }
}
