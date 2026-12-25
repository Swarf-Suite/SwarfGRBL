import Foundation
import SGCore
import SGLibrary
import SGNet
import SwiftUI
import Testing
@testable import SGUI

@MainActor @Suite struct StockControllerTests {
    let head = "(Stock: 40.00 x 30.00 x 5.00 mm)\n(Work zero [stock space]: X0.00 Y0.00 Z5.00)\n(T1: End mill - dia 4 Flat End Mill)\nG21 G90\nG0 Z5\n"

    func item(_ id: String, _ index: Int?) -> SGCore.LibraryItem {
        SGCore.LibraryItem(id: id, name: "\(id).nc", folder: "", source: "SwarfPath", size: 1, sha256: id, addedAt: 0, sourceLines: 1, streamLines: 1,
            bounds: nil, cutBounds: nil, estSeconds: 0, group: index == nil ? nil : "G", groupIndex: index)
    }

    @Test func showsWhatTheProgramLeaves() async throws {
        let c = StockController()
        let p = LoadedProgram(sha: "a", text: head + "G0 X10 Y10\nG1 Z-5.3 F500\nG1 X30\nG0 X10 Y20\nG0 Z5\n", rapidRate: 5000)
        await c.load(p, item: item("a", nil), mode: nil, library: [item("a", nil)], store: nil)
        let s = try #require(c.shown)
        #expect(!c.working && s.box.stated && s.earlier.isEmpty && abs(s.below - 0.3) < 1e-6)
        #expect(s.rapids == [8]) // back at full depth, across uncut stock

        // The second file of a set, without the first: what's been cleared isn't known, so no warning.
        let second = LoadedProgram(sha: "a2", text: "(File 2 of 3)\n" + head + "G0 X10 Y10\nG1 Z-5.3 F500\nG1 X30\nG0 X10 Y20\nG0 Z5\n", rapidRate: 5000)
        await c.load(second, item: item("a2", nil), mode: nil, library: [], store: nil)
        #expect(second.fileInSet == 2 && c.shown?.rapids == [])

        // A test cut 1 mm deep neither reaches the bottom nor (being a different bit) is checked for rapids.
        c.cutters["a"] = Cutter(shape: .ball, diameter: 6, assumed: true)
        await c.load(p, item: item("a", nil), mode: RunMode(minZ: -1), library: [], store: nil)
        #expect(c.shown?.below == 0 && c.shown?.rapids == [] && c.shown?.cutter.shape == .ball)

        // Nothing cut: a message, not an empty box.
        await c.load(LoadedProgram(sha: "b", text: "G21\nG0 X0 Y0 Z5\nG0 X10\n", rapidRate: 5000), item: item("b", nil), mode: nil, library: [], store: nil)
        #expect(c.shown == nil && c.error != nil)
        c.clear()
        #expect(c.error == nil)
    }

    @Test func aGroupsEarlierFilesHaveCutTheStock() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "sg-stock-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = try await Library.open(LibraryOptions(dataDir: dir.appending(path: "data"), root: dir.appending(path: "lib"), settleMs: 0))
        let one = head + "G0 X10 Y10\nG1 Z-2 F500\nG1 X30\nG0 Z5\n"
        let two = head + "G0 X10 Y20\nG1 Z-1 F500\nG1 X30\nG0 Z5\n"
        let other = "(Stock: 99.00 x 30.00 x 5.00 mm)\n(Work zero [stock space]: X0.00 Y0.00 Z5.00)\nG21 G90\nG0 Z5\nG0 X1 Y1\nG1 Z-1 F100\nG0 Z5\n"
        _ = try await lib.add(Data(one.utf8), AddOptions(name: "one.nc", group: "G", groupIndex: 0))
        _ = try await lib.add(Data(other.utf8), AddOptions(name: "other.nc", group: "G", groupIndex: 1))
        let b = try await lib.add(Data(two.utf8), AddOptions(name: "two.nc", group: "G", groupIndex: 2))
        let c = StockController()
        let items = await lib.items()
        await c.load(LoadedProgram(sha: b.sha256, text: two, rapidRate: 5000), item: try #require(items.first { $0.id == b.id }), mode: nil, library: items, store: lib)
        #expect(c.shown?.earlier == ["one.nc"]) // not the one from a different stock
        await lib.close()
    }

    /// The controls, drawn for a look at the layout.
    @Test func controls() async throws {
        let c = StockController()
        let p = LoadedProgram(sha: "a", text: head.replacingOccurrences(of: "(T1: End mill - dia 4 Flat End Mill)\n", with: "") + "G0 X10 Y10\nG1 Z-6.3 F500\nG1 X30\nG0 X10 Y20\nG0 Z5\n", rapidRate: 5000)
        await c.load(p, item: item("a", nil), mode: nil, library: [], store: nil)
        for (name, view) in [("stock-controls", AnyView(StockControl(stock: c, sha: "a", live: false))), ("stock-live", AnyView(StockControl(stock: c, sha: "a", live: true))),
            ("stock-cutter", AnyView(CutterEditor(cutter: Cutter(shape: .vee, diameter: 6)) { _ in }))] {
            let host = NSHostingView(rootView: view.padding(10).background(Color.obsidian).foregroundStyle(Color.offwhite).environment(\.colorScheme, .dark))
            let size = host.fittingSize
            #expect(size.width > 100 && size.width < 340)
            guard let dir = ProcessInfo.processInfo.environment["SG_SNAPSHOT_DIR"] else { continue }
            host.frame = CGRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try #require(rep.representation(using: .png, properties: [:])).write(to: URL(filePath: dir).appending(path: "\(name).png"))
        }
    }
}
