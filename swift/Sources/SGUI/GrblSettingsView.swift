// The controller's `$` settings as a table you can edit: type a new value, press Return or Set. Values are checked
// before they're sent, settings that change homing, limits or steps ask first, and the table re-reads `$$` after.

import SGCore
import SGNet
import SwiftUI

struct GrblSettingsView: View {
    @Environment(AppModel.self) private var model
    let s: AppState
    @State private var edits: [Int: String] = [:]
    @State private var confirm: (key: Int, value: String)?
    @State private var sending: Int?

    var body: some View {
        let st = s.machine.settings ?? [:]
        let keys = st.keys.compactMap { Int($0) }.sorted()
        let canEdit = s.machineReady && !s.jobActive && (s.machine.status == .idle || s.machine.status == .alarm)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Muted(keys.isEmpty ? "Connect to read the controller's settings."
                    : canEdit ? "Type a new value and press Return. Gold: differs from \(foxAlien.name)." : "Read-only while a job runs or the machine is busy.")
                Spacer()
                Button("Re-read") { model.send(.refreshSettings) }.gccButton(.ghost, .small).disabled(!canEdit)
            }
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                    ForEach(keys, id: \.self) { k in
                        row(k, st["\(k)"] ?? "", canEdit)
                    }
                }
                .padding(6)
            }
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.obsidian))
            .frame(minHeight: 120)
        }
        .alert("Change $\(confirm?.key ?? 0)?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Change") { if let c = confirm { send(c.key, c.value) } }
        } message: {
            if let c = confirm {
                Text("\(grblSettings[c.key]?.name ?? "This setting") changes how the machine homes, limits or measures its moves. "
                    + "Set $\(c.key) from \(st["\(c.key)"] ?? "?") to \(c.value)? Home again afterwards.")
            }
        }
    }

    @ViewBuilder private func row(_ k: Int, _ value: String, _ canEdit: Bool) -> some View {
        let info = grblSettings[k]
        let expected = foxAlien.expected("\(k)")
        let differs = expected.map { Double($0.value) != Double(value) } ?? false
        let text = edits[k] ?? value
        let changed = edits[k] != nil && Double(text) != Double(value)
        let problem = changed ? settingValueProblem(k, text) : nil
        GridRow {
            Text("$\(k)").font(.mono).foregroundStyle(Color.steel)
            Text(info?.name ?? "—").font(.system(size: 12)).lineLimit(1)
                .help(expected.map { "\(foxAlien.name): \($0.value). \($0.why)" } ?? "")
            TextField("", text: Binding(get: { text }, set: { edits[k] = $0 }))
                .font(.mono).gccField().frame(width: 90)
                .foregroundStyle(differs && !changed ? Color.gold : Color.offwhite)
                .disabled(!canEdit || sending != nil)
                .onSubmit { submit(k, text, value) }
            Text(info?.unit ?? "").font(.system(size: 11)).foregroundStyle(Color.steel)
            if changed {
                HStack(spacing: 4) {
                    Button("Set") { submit(k, text, value) }.gccButton(.primary, .small).disabled(problem != nil || !canEdit)
                    Button("↺") { edits[k] = nil }.gccButton(.ghost, .small).help("Put the current value back")
                }
            } else if differs, let e = expected {
                Text("should be \(e.value)").font(.system(size: 11)).foregroundStyle(Color.gold)
            } else {
                Text("")
            }
        }
        if let problem {
            GridRow {
                Text("")
                Text(problem).font(.system(size: 11)).foregroundStyle(Color.danger).gridCellColumns(4)
            }
        }
    }

    private func submit(_ k: Int, _ text: String, _ old: String) {
        let v = text.trimmingCharacters(in: .whitespaces)
        guard Double(v) != Double(old), settingValueProblem(k, v) == nil else { return }
        if settingNeedsCare(k) { confirm = (k, v) } else { send(k, v) }
    }

    private func send(_ k: Int, _ v: String) {
        sending = k
        Task {
            if await model.run(.setSetting(setting: k, value: v)) { edits[k] = nil }
            sending = nil
        }
    }
}
