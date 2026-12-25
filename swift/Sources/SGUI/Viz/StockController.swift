// The Stock view: the simulated stock for the file in the 3D view, at the point the job (or the playback slider) has
// reached. The cutting runs off the main actor (StockSimulation); this decides what to simulate and hands each result
// to the renderer.

import SGCore
import SGLibrary
import SGNet
import SwiftUI

@MainActor @Observable
final class StockController {
    struct Shown {
        var box: StockBox
        var cutter: Cutter
        /// Earlier files of the group whose cuts are already in the stock.
        var earlier: [String]
        /// Source lines (0-based) of rapid moves through standing material. Only looked for in a stock and bit the file states.
        var rapids: [Int]
        /// How far the deepest cut goes below the stock, mm.
        var below: Double
    }

    private(set) var shown: Shown?
    private(set) var working = false
    private(set) var error: String?
    /// Bits set by hand, by file content (until the app quits).
    var cutters: [String: Cutter] = [:]
    /// Where the playback is, 0…1 of the running time.
    var fraction = 1.0 { didSet { if fraction != oldValue { want() } } }
    private(set) var playing = false

    @ObservationIgnored weak var renderer: ToolpathRenderer?
    /// The source line a job has cut to; nil: the slider decides.
    @ObservationIgnored private var line: Int?
    @ObservationIgnored private var sim: StockSimulation?
    @ObservationIgnored private var seeking = false
    @ObservationIgnored private var again = false
    @ObservationIgnored private var player: Task<Void, Never>?

    /// Seconds a playback of the whole program takes.
    static let playSeconds = 15.0

    func clear() {
        stop()
        sim = nil
        shown = nil
        error = nil
        working = false
        renderer?.setStock(nil)
        renderer?.setSimTool(nil)
    }

    /// Simulate `program`. Runs in the view's task, so a change of file cancels it.
    func load(_ program: LoadedProgram, item: LibraryItem, mode: RunMode?, library: [LibraryItem], store: Library?) async {
        clear()
        working = true
        fraction = 1
        let cutter = cutters[program.sha] ?? program.cutter
        let mine = library.filter { $0.group != nil && $0.group == item.group && ($0.groupIndex ?? 0) < (item.groupIndex ?? 0) }
            .sorted { ($0.groupIndex ?? 0) < ($1.groupIndex ?? 0) }
        var before: [(name: String, sha: String, text: String)] = []
        if program.stock != nil {
            for f in mine {
                if let d = await store?.content(f.id) { before.append((f.name, f.sha256, String(decoding: d, as: UTF8.self))) }
            }
        }
        let overrides = cutters
        let work = Task.detached(priority: .utility) { () -> (StockSimulation, Shown, StockField)? in
            guard let box = program.stock.map({ StockBox(bounds: $0, stated: true) }) ?? stockBox("", program.analysis, cutter: cutter) else { return nil }
            // The group's earlier files cut the same stock first.
            var base: StockField?
            var names: [String] = []
            var bitsKnown = !cutter.assumed
            for f in before {
                guard statedStock(f.text).map({ StockBox(bounds: $0, stated: true).same(as: box) }) == true else { continue }
                let p = analyzeProgram(f.text)
                let c = overrides[f.sha] ?? Cutter(f.text, bit: p.bit)
                if c.assumed { bitsKnown = false }
                let s = StockSimulation(segments: p.segments, box: box, cutter: c, base: base)
                guard let r = await s.seek(s.end) else { return nil }
                base = r
                names.append(f.name)
            }
            let s = StockSimulation(segments: program.analysis.segments, box: box, cutter: cutter, base: base, mode: mode)
            // Through to the end once, for the warnings (and so the slider moves freely).
            guard let done = await s.seek(s.end) else { return nil }
            // Without the earlier files of its set, what they cleared would look like uncut stock.
            let known = box.stated && bitsKnown && names.count >= program.fileInSet - 1
            let rapids = known ? await s.rapidsThroughStock() : []
            let deepest = s.segments.reduce(Double.infinity) { $1.type == .feed ? min($0, $1.to.z) : $0 }
            let below = box.stated ? max(0, box.bounds.min.z - deepest) : 0
            return (s, Shown(box: box, cutter: cutter, earlier: names, rapids: rapids, below: below.isFinite ? below : 0), done)
        }
        let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        if Task.isCancelled { return }
        working = false
        guard let (s, info, field) = result else {
            error = "Nothing in this program cuts, so there's no stock to show"
            return
        }
        sim = s
        shown = info
        renderer?.setStock(field)
        want()
    }

    /// A job's progress (nil when the slider should decide).
    func follow(_ line: Int?) {
        if line != nil { stop() }
        guard line != self.line else { return }
        self.line = line
        want()
    }

    func togglePlay() {
        if playing { return stop() }
        if fraction >= 1 { fraction = 0 }
        playing = true
        player = Task { [weak self] in
            var last = ContinuousClock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(33))
                guard let self, self.playing, !Task.isCancelled else { return }
                let now = ContinuousClock.now
                self.fraction = min(1, self.fraction + (now - last) / .seconds(Self.playSeconds))
                last = now
                if self.fraction >= 1 { self.stop() }
            }
        }
    }

    func stop() {
        player?.cancel()
        player = nil
        if playing { playing = false }
    }

    /// Show the wanted point. One at a time: changes that arrive meanwhile go to the newest.
    private func want() {
        guard let sim else { return }
        if seeking { again = true; return }
        seeking = true
        let live = line
        let p = live.map { sim.position(throughLine: $0) } ?? sim.position(fraction: fraction)
        Task {
            let field = await sim.seek(p)
            seeking = false
            if sim === self.sim, let field {
                renderer?.setStock(field)
                renderer?.setSimTool(live == nil && p < sim.end ? sim.tip(p) : nil)
            }
            if again || sim !== self.sim {
                again = false
                want()
            }
        }
    }
}

/// The Stock view's controls: playback, and what's being simulated.
struct StockControl: View {
    let stock: StockController
    let sha: String?
    /// A job is showing, so the stock follows it.
    let live: Bool
    @State private var editing = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 5) {
            HStack(spacing: 8) {
                if live {
                    Text("Following the job").foregroundStyle(Color.gold)
                } else {
                    Button { stock.togglePlay() } label: { Image(systemName: stock.playing ? "pause.fill" : "play.fill").frame(width: 12) }
                        .gccButton(.ghost, .small).help("Play the cutting")
                    Slider(value: Binding(get: { stock.fraction }, set: { stock.stop(); stock.fraction = $0 }), in: 0...1)
                        .frame(width: 170).controlSize(.mini)
                    Text("\(Int((stock.fraction * 100).rounded()))%").font(.system(size: 11, design: .monospaced)).foregroundStyle(Color.steel)
                        .frame(width: 36, alignment: .trailing)
                }
            }
            .disabled(stock.shown == nil)
            if let s = stock.shown {
                let d = s.box.bounds.max - s.box.bounds.min
                Text("Stock \(short(d.x)) × \(short(d.y)) × \(short(d.z)) mm" + (s.box.stated ? "" : " (assumed)")).foregroundStyle(Color.steel)
                HStack(spacing: 6) {
                    Text("Bit \(s.cutter.label)" + (s.cutter.assumed ? " (assumed)" : "")).foregroundStyle(s.cutter.assumed ? Color.warn : Color.steel)
                    Button("Change…") { editing = true }.gccButton(.ghost, .small)
                        .popover(isPresented: $editing) {
                            CutterEditor(cutter: s.cutter) { c in
                                if let sha { stock.cutters[sha] = c }
                                editing = false
                            }
                        }
                }
                if !s.earlier.isEmpty { Text("After \(s.earlier.joined(separator: ", "))").foregroundStyle(Color.steel).lineLimit(2) }
                if s.below > 0.005 {
                    Text("Cuts \(fixed(s.below, 2)) mm below the stock").foregroundStyle(s.below > 1 ? Color.warn : Color.steel)
                }
                if let first = s.rapids.first {
                    Text("⚠ " + (s.rapids.count == 1 ? "A rapid move goes" : "\(s.rapids.count) rapid moves go")
                        + " through uncut stock\(s.rapids.count == 1 ? "" : ", first") at line \(first + 1)")
                        .foregroundStyle(Color.danger).fixedSize(horizontal: false, vertical: true)
                }
            } else if let e = stock.error {
                Text(e).foregroundStyle(Color.steel)
            } else if stock.working {
                Text("Working out the stock…").foregroundStyle(Color.steel)
            }
        }
        .font(.system(size: 11)).multilineTextAlignment(.trailing)
        .padding(.horizontal, 8).padding(.vertical, 5)
        .frame(maxWidth: 300, alignment: .trailing)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.slate.opacity(0.85)))
    }
}

/// Say which bit the simulation should use, when the file doesn't (or has it wrong). Changes the picture only.
struct CutterEditor: View {
    @State var cutter: Cutter
    let done: (Cutter) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("", selection: $cutter.shape) {
                Text("Flat").tag(Cutter.Shape.flat)
                Text("Ball").tag(Cutter.Shape.ball)
                Text("V").tag(Cutter.Shape.vee)
            }
            .pickerStyle(.segmented).labelsHidden()
            HStack(spacing: 10) {
                Field(label: "Diameter", unit: "mm") { NumberField(value: $cutter.diameter) }
                if cutter.shape == .vee { Field(label: "Angle", unit: "°") { NumberField(value: $cutter.angle) } }
            }
            Muted("Only for this picture: it doesn't change the program.")
            Button("Use this bit") {
                var c = cutter
                c.assumed = false
                done(c)
            }
            .gccButton(.primary, .small).keyboardShortcut(.defaultAction)
            .disabled(!(cutter.diameter > 0.05 && cutter.diameter <= 100) || (cutter.shape == .vee && !(cutter.angle >= 5 && cutter.angle <= 170)))
        }
        .padding(14).frame(width: 260).background(Color.slate).foregroundStyle(Color.offwhite)
    }
}
