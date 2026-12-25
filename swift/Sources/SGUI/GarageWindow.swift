// Garage mode: the window for standing at the machine. Big position read-out, big jog and job buttons, the toolpath
// and progress, and a file picker; the library, console and settings stay in the normal layout. The same panels as
// the normal window (so every check and step is the same), drawn larger through the `garage` environment value.
// View ▸ Garage Mode (⌃⌘G) turns it on and off; it goes full screen and keeps the screen on while it's open.

import SGCore
import SGNet
import SwiftUI

struct GarageWindow: View {
    @Environment(AppModel.self) private var model
    let s: AppState

    var body: some View {
        VStack(spacing: 0) {
            TopBar(s: s)
            Banners(s: s)
            HStack(alignment: .top, spacing: 14) {
                ScrollView {
                    VStack(spacing: 14) {
                        DroPanel(s: s)
                        JogPanel(s: s)
                    }
                }
                .frame(width: 460)
                .scrollIndicators(.never)

                VStack(spacing: 14) {
                    Visualizer(s: s).frame(maxWidth: .infinity, maxHeight: .infinity)
                    ProgressPanel(s: s)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                ScrollView {
                    VStack(spacing: 14) {
                        GarageFilePicker(s: s)
                        JobPanel(s: s)
                        Button { model.garage = false } label: {
                            Text("Leave garage mode").frame(maxWidth: .infinity)
                        }
                        .gccButton(.ghost).help("Back to the normal window (⌃⌘G)")
                    }
                }
                .frame(width: 440)
                .scrollIndicators(.never)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .overlay(alignment: .topTrailing) { ToastsView().padding(.top, 8).padding(.trailing, 16) }
        }
        .environment(\.garage, true)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.obsidian)
        .foregroundStyle(Color.offwhite)
        .modifier(AppSheets(s: s))
    }
}

/// Choose the file to run: the last few added or run, in a big menu (the library panel is hidden in garage mode).
struct GarageFilePicker: View {
    @Environment(AppModel.self) private var model
    let s: AppState

    var body: some View {
        let files = garageFiles(s)
        Menu {
            ForEach(files) { f in
                Button(f.folder.isEmpty ? f.name : "\(f.name)  ·  \(f.folder)") { model.previewId = f.id }
            }
        } label: {
            HStack {
                Text(model.selected?.name ?? "Choose a file…").lineLimit(1).truncationMode(.middle)
                Spacer()
                Image(systemName: "chevron.down")
            }
            .font(.system(size: 18, weight: .medium))
            .padding(.horizontal, 16).frame(height: 56)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.slate3))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.lineStrong))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .disabled(s.jobActive || files.isEmpty)
        .help("The files run most recently, then the newest added")
    }
}

/// Files for the garage picker: those run most recently (from the history), then the newest added, up to 25.
func garageFiles(_ s: AppState, limit: Int = 25) -> [LibraryItem] {
    var seen = Set<String>()
    var out: [LibraryItem] = []
    let byId = Dictionary(s.library.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    for r in s.history ?? [] {
        if let id = r.fileId, let f = byId[id], seen.insert(id).inserted { out.append(f) }
        if out.count >= limit { return out }
    }
    for f in s.library.sorted(by: { $0.addedAt > $1.addedAt }) where seen.insert(f.id).inserted {
        out.append(f)
        if out.count >= limit { break }
    }
    return out
}
