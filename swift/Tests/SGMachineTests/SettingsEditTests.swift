import Foundation
import SGCore
import Testing
@testable import SGMachine

@Suite struct SettingsEditTests {
    @Test func changesASettingAndReadsThemBack() async throws {
        let r = try await Rig.make()
        try await r.command(.setSetting(setting: 110, value: " 4500 "))
        try await until { await r.machine.settings?["110"] == "4500" }
        #expect(r.sim.received.contains("$110=4500"))
        await r.done()
    }

    @Test func refusesBadValuesBeforeSendingAnything() async throws {
        let r = try await Rig.make()
        r.sim.clearReceived()
        await expectThrows("on or off") { try await r.command(.setSetting(setting: 20, value: "2")) }
        await expectThrows("needs a number") { try await r.command(.setSetting(setting: 110, value: "fast")) }
        await expectThrows("can't be 0") { try await r.command(.setSetting(setting: 100, value: "0")) }
        await expectThrows("whole number") { try await r.command(.setSetting(setting: 3, value: "1.5")) }
        #expect(!r.sim.received.contains { $0.hasPrefix("$") && $0.contains("=") })
        await r.done()
    }

    @Test func refusedWhileAJobRuns() async throws {
        let r = try await Rig.make(Rig.sim(speed: 2))
        try await r.start("G21\nG1X50F100\n")
        await expectThrows("job is running") { try await r.command(.setSetting(setting: 110, value: "4000")) }
        try await r.command(.stop)
        await r.done()
    }

    @Test func theCommandRoundTrips() throws {
        let c = Command.setSetting(setting: 130, value: "800")
        let back = try JSONDecoder().decode(Command.self, from: JSONEncoder().encode(c))
        #expect(back == c)
    }
}
