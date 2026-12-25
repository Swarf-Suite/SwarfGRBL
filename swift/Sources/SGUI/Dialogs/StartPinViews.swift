// The start PIN: the field in the Start and Resume dialogs, and setting or removing it in Settings.

import SGCore
import SwiftUI

struct StartPinField: View {
    @Binding var pin: String
    var label = "PIN to start"

    var body: some View {
        Field(label: label) { SecureField("", text: $pin).font(.mono).gccField().frame(width: 140) }
    }
}

struct StartPinSettings: View {
    @Environment(AppModel.self) private var model
    let isSet: Bool
    @State private var current = ""
    @State private var new = ""
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 10) {
                if isSet { StartPinField(pin: $current, label: "Current PIN") }
                StartPinField(pin: $new, label: "New PIN")
                Button(isSet ? "Change" : "Set PIN") { save(new, "Start PIN \(isSet ? "changed" : "set")") }
                    .gccButton(.normal, .small).padding(.bottom, 3)
                    .disabled(busy || startPinProblem(new) != nil || (isSet && current.isEmpty))
                if isSet {
                    Button("Turn off") { save(nil, "Start PIN removed") }
                        .gccButton(.ghost, .small).padding(.bottom, 3).disabled(busy || current.isEmpty)
                    Button("Forgot it?") { Task { await model.forgetStartPin() } }
                        .gccButton(.ghost, .small).padding(.bottom, 3).disabled(busy)
                        .help("Remove the PIN with this Mac's password or Touch ID")
                }
            }
            Muted((isSet ? "On: starting or resuming a job asks for the PIN, on both Macs. " : "Off. Set 4 to 12 digits to be asked for them before a job starts or resumes, on both Macs. ")
                + "The next file of a group, carrying on after Hold, jogging, macros and Stop don't ask. Saved straight away.")
        }
    }

    private func save(_ pin: String?, _ done: String) {
        busy = true
        Task {
            if await model.run(.setStartPin(pin: pin, current: isSet ? current : nil)) {
                model.toast(.info, done)
                new = ""
            }
            current = ""
            busy = false
        }
    }
}
