// Job history: every run on either Mac, newest first. What ran, when, how long, how it ended, and (if it didn't
// finish) the line it stopped on. Click a run whose file is still in the library to select it.

import SGCore
import SGNet
import SwiftUI

struct HistoryView: View {
    @Environment(AppModel.self) private var model
    let s: AppState
    @State private var filter = ""

    var body: some View {
        let all = s.history ?? []
        let shown = filter.isEmpty ? all : all.filter { $0.fileName.localizedCaseInsensitiveContains(filter) || ($0.group ?? "").localizedCaseInsensitiveContains(filter) }
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Muted(all.isEmpty ? "Runs show here once a job ends, on either Mac." : summary(all))
                Spacer()
                TextField("Filter", text: $filter).gccField().frame(width: 140)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(shown) { r in row(r) }
                }
                .padding(6)
            }
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.obsidian))
            .frame(minHeight: 120)
        }
    }

    private func summary(_ all: [JobRecord]) -> String {
        let cut = all.filter { $0.outcome == .done && $0.mode == nil }
        let secs = cut.reduce(0) { $0 + $1.seconds }
        return "\(all.count) run\(all.count == 1 ? "" : "s") · \(cut.count) finished cut\(cut.count == 1 ? "" : "s"), \(formatDuration(secs)) cutting"
    }

    private func row(_ r: JobRecord) -> some View {
        let file = r.fileId.flatMap { id in s.library.first { $0.id == id } }
        return Button {
            if let file { model.previewId = file.id }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(when(r.endedAt)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Color.steel).frame(width: 92, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(r.fileName).font(.system(size: 12, weight: .medium)).foregroundStyle(file == nil ? Color.steel : Color.offwhite)
                            .lineLimit(1).truncationMode(.middle)
                        if let g = r.group, let n = r.groupFile, let t = r.groupFiles { Badge(text: "\(g) \(n)/\(t)") }
                        if let m = r.mode { Badge(text: m, color: .gold) }
                    }
                    Text(detail(r)).font(.system(size: 11)).foregroundStyle(Color.steel).lineLimit(2)
                }
                Spacer(minLength: 4)
                Text(formatDuration(r.seconds)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Color.steel)
                Badge(text: label(r.outcome), color: color(r.outcome))
            }
            .padding(.vertical, 3).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(file == nil ? "This file is no longer in the library" : "Select \(r.fileName)")
    }

    private func detail(_ r: JobRecord) -> String {
        var bits: [String] = []
        if r.unfinished { bits.append("stopped at line \(r.endLine + 1) of \(r.totalLines)") }
        if r.fromLine > 0 { bits.append("resumed from line \(r.fromLine + 1)") }
        if let n = r.checkErrors { bits.append(n == 0 ? "no errors" : "\(n) line\(n == 1 ? "" : "s") refused") }
        if let by = r.startedBy { bits.append("by \(by)") }
        if let on = r.ranOn, on != r.startedBy { bits.append("on \(on)") }
        if let e = r.error { bits.append(e) }
        return bits.joined(separator: " · ")
    }

    private func label(_ o: JobOutcome) -> String {
        switch o {
        case .done: "Done"
        case .stopped: "Stopped"
        case .paused: "Paused"
        case .failed: "Failed"
        case .checked: "Checked"
        }
    }

    private func color(_ o: JobOutcome) -> Color {
        switch o {
        case .done, .checked: .ok
        case .stopped, .paused: .gold
        case .failed: .danger
        }
    }

    private func when(_ ms: Double) -> String {
        let d = Date(timeIntervalSince1970: ms / 1000)
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDateInToday(d) ? "'Today' HH:mm" : Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year) ? "d MMM HH:mm" : "d MMM yyyy"
        return f.string(from: d)
    }
}
