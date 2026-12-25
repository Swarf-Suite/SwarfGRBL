// Shown when a file of a group finishes and the next needs another bit. The session has turned the
// spindle off and raises Z to the top; once the bit is changed, Done goes on to Probe Z.

import SGCore
import SGNet
import SwiftUI

struct BitChangeDialog: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let s = model.state { content(s) }
    }

    private func content(_ s: AppState) -> some View {
        let next = s.nextGroupFile
        let nextZ = next.flatMap { n in s.library.first { $0.id == n.id }?.zZero }
        let settled = s.machineReady && s.machine.status == .idle
        if s.nextSameBit, let next {
            return AnyView(DialogFrame(eyebrow: "File \(next.index + 1) of \(next.total)", title: "Same bit: no change") {
                Text(s.nextZText ?? "").fixedSize(horizontal: false, vertical: true)
                if !settled {
                    Note(.info, s.machineReady ? "Raising Z… (the machine is \(s.machine.status.rawValue))" : "The machine is not connected")
                }
            } actions: {
                Button("Later") { model.dialog = nil }.gccButton().keyboardShortcut(.cancelAction)
                    .help("Close this. Start next stays in the Job panel")
                Button("Start next…") {
                    model.dialog = nil
                    model.confirmStart = StartRequest(fileId: next.id, next: true)
                }
                .gccButton(.primary, .large).keyboardShortcut(.defaultAction)
                .disabled(!settled).help(settled ? "" : "Wait for Z to stop moving")
            })
        }
        return AnyView(DialogFrame(eyebrow: next.map { "Bit change · file \($0.index + 1) of \($0.total)" } ?? "Bit change", title: "Change the bit") {
            Text("\(s.job.fileName ?? "The last file") is done. Next: \(next?.name ?? "the next file").")
                .fixedSize(horizontal: false, vertical: true)
            Steps {
                Text("The spindle is off and Z rises to its home position. Wait for it to stop.")
                Text("Take out the old bit and fit the one for \(next?.name ?? "the next file").")
                Text(nextZ.map { "Then probe Z on the \($0 == .spoilboard ? "SPOILBOARD" : "TOP of the material")." } ?? "Then probe Z.")
            }
            if !settled {
                Note(.info, s.machineReady ? "Raising Z… (the machine is \(s.machine.status.rawValue))" : "The machine is not connected")
            }
        } actions: {
            Button("Later") { model.dialog = nil }.gccButton().keyboardShortcut(.cancelAction)
                .help("Close this. The bit-change steps stay in the Job panel")
            Button("Bit changed: probe Z") { model.dialog = .toolProbe }
                .gccButton(.primary, .large).keyboardShortcut(.defaultAction)
                .disabled(!settled).help(settled ? "" : "Wait for Z to stop moving")
        })
    }
}
