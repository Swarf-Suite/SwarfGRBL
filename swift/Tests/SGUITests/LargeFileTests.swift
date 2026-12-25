import Foundation
import Metal
import SGCore
import Testing
@testable import SGUI

/// Timings for a 3D finishing pass sized file. Run with SG_PERF=1 to print them.
@MainActor @Suite struct LargeFileTests {
    static func bigProgram(_ lines: Int) -> String {
        var out = "G21 G90\nG0 Z5\nG0 X0 Y0\nG1 Z-1 F1000\n"
        out.reserveCapacity(lines * 24)
        for i in 0..<lines {
            let x = Double(i % 1000) * 0.1, y = Double(i / 1000) * 0.1
            out += "G1 X\(fixed(i / 1000 % 2 == 0 ? x : 100 - x, 3)) Y\(fixed(y, 3)) Z\(fixed(-1 - sin(x) * 0.5, 3))\n"
        }
        return out + "M30\n"
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SG_PERF"] != nil))
    func timings() throws {
        let text = Self.bigProgram(1_000_000)
        let clock = ContinuousClock()
        var p: LoadedProgram!
        let parse = clock.measure { p = LoadedProgram(sha: "big", text: text, rapidRate: 5000) }
        let device = try #require(MTLCreateSystemDefaultDevice())
        let r = try #require(ToolpathRenderer(device: device, sampleCount: 1))
        let mesh = clock.measure { r.setProgram(p.analysis.segments, bounds: p.analysis.bounds) }
        let resume = clock.measure { _ = try? planResume(text, 900_000, ResumeOptions(machine: MachineState(), config: .defaults)) }
        let progress = clock.measure { for l in stride(from: 0, to: 1_000_000, by: 997) { r.setProgress(l) } }
        print("PERF parse \(parse) mesh \(mesh) resume \(resume) progress×1000 \(progress)")
    }
}
