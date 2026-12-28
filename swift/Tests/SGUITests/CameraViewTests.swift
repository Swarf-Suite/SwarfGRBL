import Foundation
import SGCore
import SGNet
import Testing

@testable import SGUI

@Suite struct CameraViewTests {
    @Test func aStoppedPictureIsNeverShownAsLive() {
        let now = Date(), cam = CameraStatus(name: "UGREEN Camera", on: "Garage")
        #expect(cameraNotice(cam, lastFrame: now.addingTimeInterval(-0.2), now: now) == nil)
        #expect(cameraNotice(cam, lastFrame: now.addingTimeInterval(-7), now: now) == "Not live: no picture for 7 s")
        #expect(cameraNotice(cam, lastFrame: nil, now: now) == "Waiting for the picture from Garage…")
        #expect(cameraNotice(nil, lastFrame: now, now: now) == "No camera connected")
        #expect(cameraNotice(CameraStatus(name: "c", on: "Garage", problem: "In use"), lastFrame: now, now: now) == "Garage: In use")
    }

    @Test func onlyTheMachinesMacShowsACameraByItself() {
        #expect(CameraChoice.source(nil, machine: .none) == nil)
        #expect(CameraChoice.source(nil, machine: .usb) != nil)
        #expect(CameraChoice.source(CameraChoice.off, machine: .usb) == nil)
        #expect(CameraChoice.source("Logitech BRIO", machine: .none) != nil)
    }

    @Test func setupsSavedBeforeTheCameraStillLoad() throws {
        let old = Data(#"{"role":"agent","name":"Garage","machine":"usb","hubAddress":"","trial":false,"linkCode":"A"}"#.utf8)
        let s = try JSONDecoder().decode(AppSetup.self, from: old)
        #expect(s.camera == nil && s.machine == .usb)
        var t = s
        t.camera = "UGREEN Camera"
        #expect(try JSONDecoder().decode(AppSetup.self, from: JSONEncoder().encode(t)) == t)
    }
}

@Suite struct VersionTests {
    @Test func theReportNamesBothMacs() {
        var l = LinkState(hubConnected: true, agentConnected: true, via: .hub, hubName: "Mini", agentName: "Garage")
        #expect(versionReport("2.6", l) == "Mini (hub): SwarfGRBL 2.6")
        l.peerCode = CodeVersion(version: "2.6", commit: "7c2fb330ea", dev: 7)
        #expect(versionReport("2.6", l) == "Mini (hub): SwarfGRBL 2.6\nGarage (agent): SwarfGRBL 2.6-dev.7 · 7c2fb33")
        #expect(BuildInfo(code: CodeVersion(version: "2.0.0"), repo: nil, bundle: nil).label == "dev run (no version)")
    }
}
