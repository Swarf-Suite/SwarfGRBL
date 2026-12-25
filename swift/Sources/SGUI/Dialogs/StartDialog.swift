// Confirm before starting a job: the machine may be in another room. As 1.0's StartDialog.

import SGCore
import SGNet
import SwiftUI

struct StartDialog: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let req: StartRequest
    @State private var wholeGroup = true
    @State private var busy = false
    @State private var spindleByHand = false
    @State private var zSetByHand = false
    @State var run = RunChoice()
    @State private var tracing = false
    @State private var pin = ""

    var body: some View {
        @Bindable var model = model
        if let s = model.state, let item = s.library.first(where: { $0.id == req.fileId }) {
            content(s, item)
                .sheet(isPresented: $model.probeOver) { ProbeDialog(nested: true).environment(model) }
        } else {
            DialogFrame(eyebrow: "Start job", title: "File not found") {
                Muted("The file is no longer in the library.")
            } actions: {
                Button("Close") { dismiss() }.gccButton().keyboardShortcut(.cancelAction)
            }
        }
    }

    private func content(_ s: AppState, _ item: LibraryItem) -> some View {
        let m = s.machine
        let remote = s.link.machineOn != nil && s.link.machineOn != model.name
        let mode = run.mode
        // A test run is one file; Start next tests the next file the same way.
        let following = req.next || mode != nil ? [] : s.groupFollowing(item)
        let b = item.cutBounds ?? item.bounds
        let runBounds = mode?.bounds(b) ?? b
        let modeProblem = mode?.problem(cutBounds: item.cutBounds)
        let checking = mode?.isCheck == true
        let noSpindle = checking || mode?.spindleOff == true
        let problems = s.settingProblems
        var eyebrow = req.next && s.job.group != nil ? "Start file \(s.job.group!.index + 2) of \(s.job.group!.files.count)" : "Start job"
        if remote { eyebrow += " on \(s.link.machineOn ?? "the machine")" }
        var rows = [("Estimated time", formatDuration(item.estSeconds)), ("Lines", item.streamLines.formatted())]
        if let b {
            rows.append(("Cut extents", "X \(fixed(b.min.x, 1)) → \(fixed(b.max.x, 1)) · Y \(fixed(b.min.y, 1)) → \(fixed(b.max.y, 1)) · Z \(fixed(b.min.z, 1)) → \(fixed(b.max.z, 1))"))
        }
        rows += [("Work zero (machine)", xyz(m.wco)), ("Tool now at (work)", xyz(m.wpos))]
        let overruns = checking ? [] : runBounds.map { travelOverruns($0, envelope: s.config.envelope, wco: m.wco) } ?? []
        let nextZ = req.next ? s.nextZ : nil
        let staleZ = nextZ == .stale && !zSetByHand && !checking
        // "Start next" runs a group that was checked (and confirmed) when it started.
        let offCuts = req.next || noSpindle ? [] : ([item] + (wholeGroup ? following : [])).compactMap { f in f.spindleOffCut.map { (f.name, $0) } }
        let travelBlocked = !overruns.isEmpty && m.homed == true
        // A group was started with the PIN, so its next files don't ask again.
        let needsPin = !req.next && s.config.needsStartPin
        let blocked = (needsPin && pin.isEmpty) || (!offCuts.isEmpty && !spindleByHand) || travelBlocked || staleZ || modeProblem != nil

        return DialogFrame(eyebrow: eyebrow, title: item.name, width: 600) {
            if !following.isEmpty {
                Toggle(isOn: $wholeGroup) {
                    (Text("Then run the rest of ") + Text(item.group ?? "").bold() + Text(" in order, pausing for a bit change before each: ")
                        + Text(following.map(\.name).joined(separator: " → ")).foregroundStyle(Color.steel))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            KV(rows: rows, mono: ["Cut extents", "Work zero (machine)", "Tool now at (work)"])
            ZZeroBadge(ref: item.zZero)
            RunModePicker(choice: $run, cutBounds: item.cutBounds)
            if let modeProblem { Note(.warn, "⚠ " + modeProblem + ".") }
            if !req.next, b != nil, !checking {
                HStack(spacing: 10) {
                    Button(tracing ? "Tracing…" : "Trace outline") {
                        tracing = true
                        Task {
                            _ = await model.run(.traceOutline(fileId: item.id))
                            tracing = false
                        }
                    }
                    .gccButton(.normal, .small).disabled(tracing || busy || s.job.status.isActive)
                    Muted("Moves around the cut extents above the work, spindle off, to show where the job sits on the stock.")
                }
            }
            if !overruns.isEmpty, m.homed == true {
                Note(kind: .danger) {
                    Text("⚠ " + overruns.joined(separator: "; ") + ". It can't start like this.")
                    Text(overrunAdvice(envelope: s.config.envelope, wco: m.wco)).foregroundStyle(Color.steel)
                }
            }
            if !problems.isEmpty {
                Note(.warn, "⚠ \(problems.count == 1 ? "A controller setting differs" : "\(problems.count) controller settings differ") from \(foxAlien.name): "
                    + problems.map { "$\($0.key) is \($0.actual ?? "?") (should be \($0.expected))" }.joined(separator: ", ") + ". Fix them in the banner at the top first.")
            }
            if let c = model.conflict(for: item.id) {
                Note(.warn, "This file has a conflict (\(c.kind.summary.lowercased())): this Mac's version will run.")
            }
            if nextZ == .stale {
                Note(kind: .danger) {
                    Text("⚠ " + (s.nextZText ?? ""))
                    Toggle("Z is right for the new bit (set another way: a tool setter or a collet stop)", isOn: $zSetByHand)
                }
            } else if case .sameBit = nextZ, let t = s.nextZText {
                Note(.info, t)
            }
            if !offCuts.isEmpty {
                SpindleOffConfirm(cuts: offCuts, byHand: $spindleByHand)
            }
            if m.homed != true { Note(.info, "The machine isn't homed, so moves aren't checked against its travel.") }
            if !checking { Muted(m.homed == true
                ? "Before the program runs, the cutter lifts to the top of Z, then moves along X, then Y, to the program's first point; the program lowers it there."
                : "Before the program runs, the cutter lifts to the program's highest Z (not knowing the top of travel), then moves along X, then Y, to its first point.") }
            if !checking { VStack(alignment: .leading, spacing: 6) {
                check(mode?.raiseZ != nil ? "The right bit fitted and tight (it runs \(short(run.raise)) mm up)" : "Stock clamped and the right bit fitted and tight")
                if req.next, s.nextSameBit {
                    // Z carries over from the last file (the note above).
                } else if req.next {
                    HStack(spacing: 8) {
                        check("Z re-probed with the new bit, " + zZeroCheck(item.zZero).prefix(1).lowercased() + zZeroCheck(item.zZero).dropFirst())
                        if nextZ == .reset { Text("(done)").foregroundStyle(Color.gold) } else {
                            Button("Probe Z") { model.openProbe() }.gccButton(.outlineGold, .small)
                        }
                    }
                } else {
                    check("Work zero set for this file (X, Y and Z)")
                    check(zZeroCheck(item.zZero))
                }
                if let r = foxAlien.spindleReminder, !m.simulated { check(r) }
                check("Dust collection on, and nobody near the machine")
                if remote { check("Someone can reach the machine's emergency stop") }
            } }
            if needsPin { StartPinField(pin: $pin) }
        } actions: {
            Button("Cancel") { dismiss() }.gccButton().keyboardShortcut(.cancelAction).disabled(busy)
            Button(busy ? "Starting…" : (req.next ? "▶ Start next" : "▶ Start") + (mode == nil ? "" : " · \(run.kind.rawValue.lowercased())")) {
                busy = true
                Task {
                    let ok = await model.run(req.next ? .startNext(zSet: zSetByHand ? true : nil, mode: mode) : .start(
                        fileId: item.id, group: following.isEmpty ? nil : wholeGroup, fromLine: nil, spindleOff: offCuts.isEmpty ? nil : true,
                        mode: mode, pin: needsPin ? pin : nil))
                    busy = false
                    pin = ""
                    if ok { dismiss() }
                }
            }
            .gccButton(.primary, .large).keyboardShortcut(.defaultAction).disabled(busy || blocked)
            .help(travelBlocked ? "The program goes outside the machine's travel from this work zero"
                : staleZ ? "Probe Z with the new bit first" : modeProblem ?? (needsPin && pin.isEmpty ? "Enter the PIN first" : ""))
        }
    }

    private func check(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "square").font(.system(size: 11)).foregroundStyle(Color.gold)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A program that cuts with the spindle off: GRBL would drive a still cutter into the work, and the spindle button
/// can't start a spindle the program never turned on. Starting needs the box ticked.
struct SpindleOffConfirm: View {
    /// File name and 0-based source line of its first spindle-off cut.
    let cuts: [(String, Int)]
    @Binding var byHand: Bool

    var body: some View {
        Note(kind: .danger) {
            Text("⚠ " + cuts.map { "\($0.0) cuts with the spindle off from line \($0.1 + 1)" }.joined(separator: "; ")
                + ": the program never starts the spindle (M3 with an S speed) before it. SwarfGRBL's spindle button can't start it either.")
            Text("Add M3 S… to the program (in Fretboard Modeller: set Max spindle above 0) and send it again.")
                .foregroundStyle(Color.steel)
            Toggle("The spindle is started by hand for this job", isOn: $byHand)
        }
    }
}
