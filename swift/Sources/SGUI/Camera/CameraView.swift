// The webcam picture over the 3D view: a small one in the corner, or filling the view. A picture that has stopped
// is dimmed and says so: it must never pass for a live one.

import ImageIO
import SGNet
import SwiftUI

enum CameraSize: String { case off, corner, full }

@MainActor @Observable
final class CameraPlayer {
    private(set) var image: CGImage?
    private(set) var lastFrame: Date?

    /// Show frames until the task is cancelled (the view went away).
    func play(_ relay: CameraRelay) async {
        image = nil
        lastFrame = nil
        for await jpeg in await relay.watch() {
            guard let i = await Task.detached(priority: .userInitiated, operation: { CameraPlayer.decode(jpeg) }).value else { continue }
            image = i
            lastFrame = Date()
        }
    }

    nonisolated static func decode(_ jpeg: Data) -> CGImage? {
        guard let s = CGImageSourceCreateWithData(jpeg as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(s, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }
}

/// What to say over the picture; nil while it's live.
func cameraNotice(_ c: CameraStatus?, lastFrame: Date?, now: Date) -> String? {
    guard let c else { return "No camera connected" }
    if let p = c.problem { return "\(c.on): \(p)" }
    guard let lastFrame else { return "Waiting for the picture from \(c.on)…" }
    let age = now.timeIntervalSince(lastFrame)
    return age > 2 ? "Not live: no picture for \(Int(age)) s" : nil
}

struct CameraView: View {
    @Environment(AppModel.self) private var model
    let camera: CameraStatus?
    @Binding var size: CameraSize
    @State private var player = CameraPlayer()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { t in
            let notice = cameraNotice(camera, lastFrame: player.lastFrame, now: t.date)
            ZStack {
                Color.black
                if let i = player.image {
                    Image(decorative: i, scale: 1).resizable().interpolation(.medium).aspectRatio(contentMode: .fit).opacity(notice == nil ? 1 : 0.3)
                }
                if let notice {
                    Text(notice).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Color.warn).multilineTextAlignment(.center)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.obsidian.opacity(0.85))).padding(12)
                }
            }
            .overlay(alignment: .topLeading) {
                HStack(spacing: 6) {
                    Dot(ok: notice == nil)
                    Text(camera.map { size == .full ? "\($0.on) · \($0.name)" : $0.on } ?? "Camera").lineLimit(1)
                }
                .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.offwhite)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Capsule().fill(Color.obsidian.opacity(0.7))).padding(8)
            }
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 4) {
                    if model.canRecord { TimelapseButton() }
                    Button { size = size == .full ? .corner : .full } label: {
                        Image(systemName: size == .full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    }
                    .gccButton(.normal, .small).help(size == .full ? "Back to the corner" : "Fill the view")
                    Button { size = .off } label: { Image(systemName: "xmark") }.gccButton(.normal, .small).help("Close the camera")
                }
                .padding(6)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: size == .full ? 8 : 6))
        .overlay(RoundedRectangle(cornerRadius: size == .full ? 8 : 6).strokeBorder(Color.lineStrong))
        .task(id: model.instance.map(ObjectIdentifier.init)) {
            if let relay = model.instance?.camera { await player.play(relay) }
        }
    }
}

func timelapseLabel(_ seconds: Double) -> String {
    seconds == 0 ? "Automatically (a job makes about 30 s)" : seconds == 1 ? "Every second" : "Every \(seconds.formatted()) seconds"
}

/// Record a time-lapse, or stop it.
struct TimelapseButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let t = model.timelapse
        Button { model.toggleTimelapse() } label: {
            HStack(spacing: 4) {
                Image(systemName: t.recording ? "stop.fill" : "record.circle").foregroundStyle(Color.danger)
                if t.recording { Text(t.holding ? "Paused" : t.frames.formatted()).monospacedDigit() }
            }
        }
        .gccButton(.normal, .small)
        .disabled(!t.recording && model.state?.camera == nil)
        .help(t.recording ? "Recording a time-lapse (\(t.frames.formatted()) frames). Click to stop and save it" : "Record a time-lapse (options in the Time-lapse menu)")
    }
}
