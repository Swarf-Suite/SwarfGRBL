import Foundation
import SGCore
import Testing

@Suite struct StartPinTests {
    @Test func acceptsOnlyThePinThatWasSet() {
        var c = MachineConfig.defaults
        #expect(!c.needsStartPin && c.acceptsStartPin(nil))
        c.apply(MachineConfigPatch(startPin: hashStartPin("2468")))
        #expect(c.needsStartPin && c.startPin?.contains("2468") == false)
        #expect(c.acceptsStartPin("2468") && !c.acceptsStartPin("2469") && !c.acceptsStartPin("") && !c.acceptsStartPin(nil))
        c.apply(MachineConfigPatch(safeZ: 9))
        #expect(c.needsStartPin)
        c.apply(MachineConfigPatch(startPin: ""))
        #expect(!c.needsStartPin && c.acceptsStartPin(nil))
    }

    @Test func pinsAreFourToTwelveDigits() {
        #expect(startPinProblem("1234") == nil && startPinProblem("123456789012") == nil)
        for bad in ["", "123", "1234567890123", "12a4", "１２３４"] { #expect(startPinProblem(bad) != nil) }
    }

    /// A setup saved before there was a PIN, and commands with and without one.
    @Test func savedShapes() throws {
        let old = try JSONEncoder().encode(MachineConfig.defaults)
        #expect(!String(decoding: old, as: UTF8.self).contains("startPin"))
        #expect(try JSONDecoder().decode(MachineConfig.self, from: old) == .defaults)
        for c in [Command.start(fileId: "a", group: nil, fromLine: 3, pin: "1234"), .setStartPin(pin: "1234", current: nil), .setStartPin(pin: nil, current: "1234")] {
            #expect(try JSONDecoder().decode(Command.self, from: JSONEncoder().encode(c)) == c)
        }
    }
}
