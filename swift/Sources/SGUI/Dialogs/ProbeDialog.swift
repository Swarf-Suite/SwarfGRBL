// Probing with the Z touch plate or the FoxAlien XYZ block. The plate: put it on the stock under the bit, clip
// the lead on, and the controller touches down twice and sets work Z0 to the stock surface (as 1.0's ProbeDialog).
// The block, front side up on a stock corner: Z, X, Y or all three; reverse side up anywhere on the stock: Z only.
// Zeroing X or Y needs the bit's diameter, typed in every time (never remembered: the bit may have changed).

import SGCore
import SGNet
import SwiftUI

struct ProbeDialog: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Shown above the start or surfacing dialog.
    var nested = false
    /// After a bit change: jog buttons to bring the bit down to the plate, and OK (back to the main
    /// window and Start next) in place of Probe and Cancel once it has probed. Z only.
    var toolChange = false
    @State private var started: Double?
    @State private var axes = ProbeAxes.xyz
    @State private var side = BlockSide.front
    @State private var corner = StockCorner.frontLeft
    /// Empty each time the dialog opens, and again after each probe.
    @State private var bitDiameter = 0.0

    var body: some View {
        if let s = model.state { content(s) }
    }

    private func request(_ p: ProbeConfig) -> ProbeRequest {
        guard p.device == .block else { return .z }
        let a: ProbeAxes = toolChange || side == .reverse ? .z : axes
        return ProbeRequest(axes: a, side: side, corner: corner, bitDiameter: a.setsXY && bitDiameter > 0 ? bitDiameter : nil)
    }

    private func content(_ s: AppState) -> some View {
        let m = s.machine
        let p = s.config.probe
        let block = p.device == .block
        let req = request(p)
        let g = ProbeGeometry(req, p)
        let probing = m.probing == true
        let result = started.flatMap { t in m.lastProbe.flatMap { $0.t >= t ? $0 : nil } }
        let blocked = s.probeBlocked(req)
        let done = toolChange && result?.ok == true
        let eyebrow = toolChange ? "Probe Z · after the bit change" : block ? "Probe \(req.axes.label)" : "Probe Z"
        return DialogFrame(eyebrow: eyebrow, title: block ? "XYZ touch block" : "Touch plate", width: block ? 600 : 540) {
            if block { blockChoices(req) }
            steps(s, p, req)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow {
                    Text(block ? "Block" : "Plate thickness").foregroundStyle(Color.steel)
                    HStack(spacing: 8) {
                        if block {
                            Text("\(short(g.thickness)) mm \(side == .front ? "front side up" : "reverse side up")"
                                + (req.axes.setsXY ? ", lip \(short(p.block.xyOffset)) mm" : ""))
                        } else if p.plateThickness > 0 {
                            Text("\(short(p.plateThickness)) mm")
                        } else {
                            Text("not set").foregroundStyle(Color.danger)
                        }
                        if nested {
                            Muted("(change it in Settings)")
                        } else {
                            Button("Change") {
                                dismiss()
                                model.dialog = .settings
                            }
                            .gccButton(.ghost, .small)
                        }
                    }
                }
                GridRow {
                    Text("Sequence").foregroundStyle(Color.steel)
                    Text(sequence(p, req, g)).fixedSize(horizontal: false, vertical: true)
                }
                GridRow {
                    Text("Tool now at (work Z)").foregroundStyle(Color.steel)
                    Text(fixed(m.wpos.z, 3)).font(.mono)
                }
            }
            if toolChange, !done { ProbeJog(s: s) }
            if probing { Note(.info, "Probing… Press Stop probing below (or STOP at the top) to halt it.") }
            if let r = result {
                Note(kind: r.ok ? .ok : .danger) { Text(r.ok ? "Done. " : "Failed. ").bold() + Text(r.message) }
                if done { Muted("Unclip the lead and take the \(block ? "block" : "plate") away, then press OK and Start next.") }
            }
            if !probing, !done { BlockedHint(text: blocked) }
        } actions: {
            if probing { Button("Stop probing") { model.send(.stop) }.gccButton(.danger, .large) }
            if done {
                Button("OK") { close() }.gccButton(.primary, .large).keyboardShortcut(.defaultAction)
                    .help("Back to the main window: take the \(block ? "block" : "plate") away, then Start next")
            } else {
                Button(result?.ok == true ? "Close" : "Cancel") { close() }.gccButton().keyboardShortcut(.cancelAction).disabled(probing)
                Button(probing ? "Probing…" : result?.ok == true ? "Probe again" : "↧ Probe \(req.axes.label)") {
                    started = nowMs() - 50
                    model.send(.probe(request: req))
                    bitDiameter = 0 // asked for again next time
                }
                .gccButton(.primary, .large).keyboardShortcut(.defaultAction)
                .disabled(blocked != nil || probing).help(blocked ?? "")
            }
        }
        .interactiveDismissDisabled(probing)
    }

    /// Which way up the block is, what to zero, which corner, and the bit.
    @ViewBuilder private func blockChoices(_ req: ProbeRequest) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
            GridRow {
                Text("Block").foregroundStyle(Color.steel)
                Picker("", selection: $side) {
                    Text("Front side up, on a corner").tag(BlockSide.front)
                    Text("Reverse side up (Z only)").tag(BlockSide.reverse)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 360)
            }
            if side == .front, !toolChange {
                GridRow {
                    Text("Zero").foregroundStyle(Color.steel)
                    Picker("", selection: $axes) {
                        ForEach(ProbeAxes.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 360)
                }
                if axes.setsXY {
                    GridRow(alignment: .top) {
                        Text("Stock corner").foregroundStyle(Color.steel)
                        HStack(alignment: .top, spacing: 14) {
                            CornerPicker(corner: $corner)
                            Muted("Seen from the front of the machine. The block hooks over this corner of the stock, with its lips against the two edges.")
                                .frame(maxWidth: 240, alignment: .leading)
                        }
                    }
                    GridRow {
                        Text("Bit diameter").foregroundStyle(Color.steel)
                        HStack(spacing: 8) {
                            NumberField(value: $bitDiameter, placeholder: "required", zeroEmpty: true).frame(width: 90)
                            Text("mm").foregroundStyle(Color.steel)
                            Muted("Measure the cutting diameter (or use a gauge pin). Asked for every time.")
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func steps(_ s: AppState, _ p: ProbeConfig, _ req: ProbeRequest) -> some View {
        let light = HStack(spacing: 8) {
            Text("Test the circuit: touch the \(p.device == .block ? "block" : "plate") to the bit. The light should turn gold.")
            HStack(spacing: 5) {
                Circle().fill(s.probeTouching ? Color.gold : Color.steelDim).frame(width: 9, height: 9)
                Text(s.probeTouching ? "Touching" : "Open").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(s.probeTouching ? Color.goldBright : Color.steel)
            }
        }
        if p.device == .plate {
            Steps {
                Text("Jog the bit over the stock, within \(short(p.maxTravel)) mm of the plate's top.")
                Text("Put the plate flat on the stock under the bit and clip the lead to the bit.")
                light
            }
        } else if req.side == .reverse {
            Steps {
                Text("Lay the block reverse side up (lips pointing up) flat on the stock, on paper if the stock is thin metal.")
                Text("Clip the magnet to the collet nut and jog the bit over the middle of the block, within \(short(p.maxTravel)) mm of it.")
                light
            }
        } else {
            Steps {
                Text((req.axes.setsXY
                    ? "Hook the block over the \(req.corner.label.lowercased()) corner of the stock, front side up, lips tight against both edges."
                    : "Hook the block front side up over a corner of the stock, lips against the edges. It can't sit flat in the middle: it would rest on its lips.")
                    + " The stock must be at least \(short(p.block.lipDepth)) mm thick; for thinner stock, or away from the edges, use it reverse side up (Z only).")
                Text("Clip the magnet to the collet nut and jog the bit over the dot, within \(short(p.maxTravel)) mm of the top.")
                light
                if req.axes.setsXY {
                    Text("Keep clear: the bit goes out past the block's sides and comes down beside them. Clamps and the stock must be at least \(short(ProbeGeometry.sideClearance + 2)) mm away from the block's faces.")
                }
            }
        }
    }

    private func sequence(_ p: ProbeConfig, _ req: ProbeRequest, _ g: ProbeGeometry) -> String {
        var text = "Down at \(short(g.seekFeed)) mm/min (up to \(short(p.maxTravel)) mm), lift \(short(ProbeGeometry.backoff)) mm, touch again at \(short(g.latchFeed)) mm/min"
        if req.axes.setsXY {
            let sides = [req.axes.setsX ? "X" : nil, req.axes.setsY ? "Y" : nil].compactMap { $0 }.joined(separator: " then ")
            text += ", lift, then for \(sides): out past the side, down \(short(p.block.sideDepth)) mm below the top, touch the side twice, back over the dot"
            text += ". Then set \(req.axes.label) together (nothing changes if any touch fails)"
        } else {
            text += ", set Z"
        }
        return text + ", and lift to Z\(short(g.thickness + p.retract))"
    }

    private func close() {
        if nested { model.probeOver = false } else { dismiss() }
    }
}

/// Four corners of the stock, as a plan view from the front of the machine (back at the top).
struct CornerPicker: View {
    @Binding var corner: StockCorner

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3).fill(Color.steelDim.opacity(0.25))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.steelDim))
                .frame(width: 96, height: 64)
            Text("stock").font(.system(size: 10)).foregroundStyle(Color.steel)
            VStack(spacing: 40) {
                HStack(spacing: 72) { dot(.backLeft); dot(.backRight) }
                HStack(spacing: 72) { dot(.frontLeft); dot(.frontRight) }
            }
        }
        .frame(width: 124, height: 84)
        .overlay(alignment: .bottom) { Text("front").font(.system(size: 9)).foregroundStyle(Color.steel).offset(y: 10) }
        .padding(.bottom, 8)
    }

    private func dot(_ c: StockCorner) -> some View {
        Button { corner = c } label: {
            Circle().fill(c == corner ? Color.gold : Color.clear)
                .overlay(Circle().stroke(c == corner ? Color.goldBright : Color.steel, lineWidth: 1.5))
                .frame(width: 18, height: 18).contentShape(Circle())
        }
        .buttonStyle(.plain).help(c.label)
    }
}

/// Jog buttons inside the probe dialog (the window's jog keys don't reach a sheet), to bring the new bit
/// down to within the probe's reach of the plate.
struct ProbeJog: View {
    @Environment(AppModel.self) private var model
    let s: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Jog").foregroundStyle(Color.steel).frame(width: 34, alignment: .leading)
                ForEach(s.config.jogSteps, id: \.self) { v in
                    Button("\(fixed(v, v < 1 ? 1 : 0)) mm") { model.jogStep = v }.gccButton(.normal, .small, active: v == model.jogStep)
                }
            }
            HStack(spacing: 6) {
                Color.clear.frame(width: 34, height: 1)
                jog("X−", -1, 0, 0)
                jog("X+", 1, 0, 0)
                jog("Y−", 0, -1, 0)
                jog("Y+", 0, 1, 0)
                Color.clear.frame(width: 6, height: 1)
                jog("Z+  ↑", 0, 0, 1)
                jog("Z−  ↓", 0, 0, -1)
                Button("■") { model.send(.jogCancel) }.gccButton(.ghost).disabled(!s.machineReady).help("Cancel jog")
            }
        }
        .disabled(!s.canJog)
    }

    private func jog(_ label: String, _ x: Double, _ y: Double, _ z: Double) -> some View {
        Button(label) { model.jog(x, y, z) }.gccButton().font(.system(size: 13, weight: .semibold))
    }
}
