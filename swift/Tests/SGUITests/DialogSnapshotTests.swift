// Renders each dialog offscreen to PNG when SG_SNAPSHOT_DIR is set (for looking at layout
// without a window on screen); otherwise just checks they lay out.

import AppKit
import Foundation
import SGCore
import SGNet
import SwiftUI
import Testing
@testable import SGUI

@MainActor @Suite struct DialogSnapshotTests {
    func model() -> AppModel {
        let m = AppModel()
        var s = AppState(
            link: LinkState(hubConnected: true, agentConnected: true, via: .hub), machine: MachineState(), job: JobState(),
            library: [
                LibraryItem(id: "a", name: "body-pocket.nc", folder: "", source: "Swarf", size: 1000, sha256: "a", addedAt: 0, sourceLines: 400,
                    streamLines: 380, bounds: Bounds(min: Vec3(-20, -10, -6), max: Vec3(120, 80, 5)),
                    cutBounds: Bounds(min: Vec3(-20, -10, -6), max: Vec3(120, 80, 0)), estSeconds: 1260, group: "Body", groupIndex: 0),
                LibraryItem(id: "b", name: "body-profile.nc", folder: "", source: "Swarf", size: 1000, sha256: "b", addedAt: 0, sourceLines: 1,
                    streamLines: 1, bounds: nil, cutBounds: nil, estSeconds: 0, group: "Body", groupIndex: 1),
            ],
            folders: [], libraryRoot: nil, macros: [], config: .defaults, console: [])
        s.link.machineOn = "Garage"
        s.machine.connection = .connected
        s.machine.status = .idle
        s.machine.port = "/dev/cu.usbserial-110"
        s.machine.firmware = "Grbl 1.1h"
        s.machine.homed = true
        s.machine.wco = Vec3(120, 140, -30)
        s.machine.wpos = Vec3(0, 0, 5)
        var st = Dictionary(uniqueKeysWithValues: foxAlien.settings.map { ($0.key, $0.value) })
        st["22"] = "0"
        st["130"] = "400"; st["131"] = "400"; st["132"] = "55"
        s.machine.settings = st
        s.job.status = .stopped
        s.job.fileId = "a"
        s.job.fileName = "body-pocket.nc"
        s.job.resumeLine = 120
        m.state = s
        return m
    }

    func render(_ name: String, _ view: some View, _ m: AppModel) throws {
        let host = NSHostingView(rootView: view.environment(m).environment(\.colorScheme, .dark))
        let size = host.fittingSize
        #expect(size.width > 100 && size.height > 100)
        guard let dir = ProcessInfo.processInfo.environment["SG_SNAPSHOT_DIR"] else { return }
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: .darkAqua)
        w.contentView = host
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:])).write(to: URL(filePath: dir).appending(path: "dialog-\(name).png"))
    }

    /// The position panel's rows (Zero, →0, Home) fit the left column with the longest positions.
    @Test func positionPanel() async throws {
        let m = model()
        var s = try #require(m.state)
        s.machine.wpos = Vec3(-800, -800, -120)
        s.machine.mpos = Vec3(-800, -800, -120)
        m.state = s
        let host = NSHostingView(rootView: DroPanel(s: s).fixedSize().environment(m))
        #expect(host.fittingSize.width <= 330, "needs \(host.fittingSize.width) pt")
        try render("position", DroPanel(s: s).frame(width: 330), m)
    }

    /// A group waiting for its second file's bit.
    @Test func bitChange() async throws {
        let m = model()
        var s = try #require(m.state)
        s.job.status = .toolchange
        s.job.group = JobGroup(name: "Body", files: [GroupFile(id: "a", name: "body-pocket.nc"), GroupFile(id: "b", name: "body-profile.nc")], index: 0)
        m.state = s
        try render("bitchange", BitChangeDialog(), m)
    }

    /// Files with the same bit: no change. Then another bit, Z not set again: Start next is held back.
    @Test func groupBits() async throws {
        let m = model()
        var s = try #require(m.state)
        let six = BitInfo(label: "T1: 6 mm flat — Ø6 Flat end mill", diameter: 6)
        s.job.status = .toolchange
        s.job.finishedAt = 1000
        s.job.zOffsetAtEnd = s.machine.wco[2]
        s.job.group = JobGroup(name: "Body", files: [
            GroupFile(id: "a", name: "body-pocket.nc", bit: six, zOffset: -30, zProbedAt: nowMs() - 600_000),
            GroupFile(id: "b", name: "body-profile.nc", bit: six),
        ], index: 0)
        s.macros = [Macro(id: "park", name: "Park at back corner", gcode: "G53 G0 Z-2", pinned: true),
                    Macro(id: "lift", name: "Lift Z 10 mm", gcode: "G91 G0 Z10", pinned: true)]
        m.state = s
        try render("bitchange-samebit", BitChangeDialog(), m)
        try render("start-next-samebit", StartDialog(req: StartRequest(fileId: "b", next: true)), m)
        try render("position-pinned", DroPanel(s: s).frame(width: 330), m)
        s.job.group!.files[1].bit = BitInfo(label: "T1: 3 mm ball — Ø3 Ball end mill", diameter: 3)
        m.state = s
        try render("start-next-stale", StartDialog(req: StartRequest(fileId: "b", next: true)), m)
        // A program past the end of travel from this work zero.
        s.job = JobState()
        s.machine.wco = Vec3(-10, -10, -30)
        m.state = s
        try render("start-overrun", StartDialog(req: StartRequest(fileId: "a", next: false)), m)
    }

    /// With a start PIN set, Start, Resume and Settings show its field.
    @Test func startPin() async throws {
        let m = model()
        try render("pin-off", StartPinSettings(isSet: false).padding(20).frame(width: 640), m)
        m.state?.config.startPin = hashStartPin("2468")
        try render("start-pin", StartDialog(req: StartRequest(fileId: "a", next: false)), m)
        try render("resume-pin", ResumeDialog(), m)
        try render("pin-on", StartPinSettings(isSet: true).padding(20).frame(width: 640), m)
    }

    /// Test runs: the Start dialog's choices, the job badge and check results.
    @Test func runModes() async throws {
        let m = model()
        try render("start-testcut", StartDialog(req: StartRequest(fileId: "a", next: false), run: RunChoice(kind: .test, minZ: -0.5)), m)
        try render("start-aircut", StartDialog(req: StartRequest(fileId: "a", next: false), run: RunChoice(kind: .air)), m)
        try render("start-check", StartDialog(req: StartRequest(fileId: "a", next: false), run: RunChoice(kind: .check)), m)
        try render("start-testcut-nochange", StartDialog(req: StartRequest(fileId: "a", next: false), run: RunChoice(kind: .test, minZ: -50)), m)
        var s = try #require(m.state)
        s.job.status = .done
        s.job.fileId = "a"
        s.job.fileName = "body-pocket.nc"
        s.job.totalLines = 400
        s.job.ackedLines = 400
        s.job.mode = RunMode(check: true)
        s.job.checkErrors = [CheckError(line: 11, text: "G1X20", message: "error:22: Feed rate has not yet been set or is undefined"),
                             CheckError(line: 87, text: "G2X5Y5", message: "error:33: Motion target is invalid")]
        m.state = s
        try render("job-check-errors", JobPanel(s: s).frame(width: 330), m)
        s.job.status = .running
        s.job.ackedLines = 120
        s.job.mode = RunMode(raiseZ: 10, spindleOff: true)
        s.job.checkErrors = nil
        m.state = s
        try render("job-aircut", JobPanel(s: s).frame(width: 330), m)
    }

    @Test func grblSettings() async throws {
        let m = model()
        try render("grbl-settings", GrblSettingsView(s: m.state!).frame(width: 520, height: 600), m)
    }

    @Test func jobHistory() async throws {
        let m = model()
        let now = Date().timeIntervalSince1970 * 1000
        let file = m.state!.library.first
        m.state?.history = [
            JobRecord(id: "4", fileId: file?.id, fileName: file?.name ?? "pocket.nc", startedAt: now - 2_000_000, endedAt: now - 600_000,
                      seconds: 1380, outcome: .done, startedBy: "Design", ranOn: "Garage", endLine: 900, totalLines: 900),
            JobRecord(id: "3", fileId: nil, fileName: "sign-outline.nc", group: "Sign", groupFile: 2, groupFiles: 3,
                      startedAt: now - 9_000_000, endedAt: now - 8_000_000, seconds: 950, outcome: .stopped, startedBy: "Garage",
                      ranOn: "Garage", endLine: 411, totalLines: 1200),
            JobRecord(id: "2", fileId: nil, fileName: "sign-outline.nc", startedAt: now - 90_000_000, endedAt: now - 89_000_000,
                      seconds: 300, outcome: .done, startedBy: "Garage", mode: "Test cut to Z -0.5", endLine: 1200, totalLines: 1200),
            JobRecord(id: "1", fileId: nil, fileName: "sign-outline.nc", startedAt: now - 99_000_000, endedAt: now - 98_000_000,
                      seconds: 12, outcome: .checked, startedBy: "Garage", mode: "Check", endLine: 1200, totalLines: 1200, checkErrors: 2),
        ]
        try render("history", HistoryView(s: m.state!).frame(width: 520, height: 360), m)
    }

    /// Garage mode: the big layout, with the machine idle and a file selected.
    @Test func garage() async throws {
        let m = model()
        m.previewId = m.state?.library.first?.id
        try render("garage", GarageWindow(s: m.state!).frame(width: 1500, height: 940), m)
        // The file picker: files run lately first, then the newest added.
        var s = m.state!
        let last = try #require(s.library.last)
        s.history = [JobRecord(id: "r", fileId: last.id, fileName: last.name, startedAt: 0, endedAt: 1, seconds: 1, outcome: .done, endLine: 1, totalLines: 1)]
        #expect(garageFiles(s).first?.id == last.id)
        #expect(garageFiles(s).count == min(25, s.library.count))
    }

    @Test func dialogs() async throws {
        let m = model()
        try render("start", StartDialog(req: StartRequest(fileId: "a", next: false)), m)
        try render("probe", ProbeDialog(), m)
        try render("probe-toolchange", ProbeDialog(toolChange: true), m)
        try render("surfacing", SurfacingDialog(), m)
        try render("settings", SettingsView(), m)
        try render("startup", StartupCheck(s: m.state!).frame(width: 900), m)
    }

    /// The probe dialog and settings with the FoxAlien XYZ block.
    @Test func probeBlock() async throws {
        let m = model()
        m.state?.config.probe.device = .block
        try render("probe-block", ProbeDialog(), m)
        try render("probe-block-toolchange", ProbeDialog(toolChange: true), m)
        try render("settings-block", SettingsView(), m)
    }

    /// This Mac's role, with the pairing code on each side.
    @Test func setup() async throws {
        let m = model()
        try render("setup-hub", SetupView(initial: AppSetup(role: .hub, name: "Design", machine: .none, linkCode: "K7QH-3XMP-9TWD"), isFirstRun: false), m)
        try render("setup-agent", SetupView(initial: AppSetup(role: .agent, name: "Garage", machine: .usb), isFirstRun: false), m)
    }
}
