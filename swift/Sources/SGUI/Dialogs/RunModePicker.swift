// The Start dialog's run choice: cut as planned, or a test run (shallower, in the air, or only checked by GRBL).

import SGCore
import SwiftUI

enum RunKind: String, CaseIterable, Identifiable {
    case cut = "Cut", test = "Test cut", air = "Air cut", check = "Check"
    var id: String { rawValue }
}

/// What the dialog's fields pick; nil for a normal cut.
struct RunChoice: Equatable {
    var kind = RunKind.cut
    /// Test cut: the deepest work Z allowed (mm).
    var minZ = -0.5
    /// Air cut: how far up (mm).
    var raise = RunMode.airCutDefault
    var spindleOff = true

    var mode: RunMode? {
        switch kind {
        case .cut: nil
        case .test: RunMode(minZ: minZ)
        case .air: RunMode(raiseZ: raise, spindleOff: spindleOff ? true : nil)
        case .check: RunMode(check: true)
        }
    }
}

struct RunModePicker: View {
    @Binding var choice: RunChoice
    /// The file's cut extents (work Z), for the hints.
    let cutBounds: Bounds?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Run", selection: $choice.kind) {
                ForEach(RunKind.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .frame(maxWidth: .infinity, alignment: .leading)
            switch choice.kind {
            case .cut:
                EmptyView()
            case .test:
                HStack(spacing: 8) {
                    Text("Cut no deeper than Z")
                    NumberField(value: $choice.minZ).frame(width: 80)
                    Text("mm").foregroundStyle(Color.steel)
                }
                Muted("Every move below it runs at it instead; the file and the work zero don't change."
                    + (cutBounds.map { " The file cuts down to Z \(fixed($0.min.z, 2))." } ?? ""))
            case .air:
                HStack(spacing: 8) {
                    Text("Run it")
                    NumberField(value: $choice.raise).frame(width: 70)
                    Text("mm above the work").foregroundStyle(Color.steel)
                }
                Toggle("Leave the spindle off", isOn: $choice.spindleOff)
                Muted("Every Z in the program is raised, so the cutter follows the whole path in the air: watch where it goes "
                    + "and how. Z zero itself doesn't change.")
            case .check:
                Muted("GRBL reads every line in check mode ($C) and reports what it would refuse, without moving. "
                    + "It takes seconds; afterwards it resets itself, keeping the position and homing.")
            }
        }
    }
}
