// The toolpath in Metal, as 1.0's viz/scene.ts: Z up, mm, everything in work coordinates (the
// machine travel box is shifted by the work offset). Lines for the program (to cut, cut, rapids),
// a grid on Z0, the travel box, work-zero axes and a cone for the tool. Draws only when something
// changed. Cut colouring rewrites just the colours that changed, in place.

import AppKit
import SGCore
import Metal
import MetalKit
import simd

private let shaderSource = """
#include <metal_stdlib>
using namespace metal;

struct Uniforms { float4x4 mvp; float2 viewport; float width; float floorZ; };
struct VOut { float4 position [[position]]; float4 color; };

vertex VOut vmain(uint vid [[vertex_id]],
                  const device packed_float3 *pos [[buffer(0)]],
                  const device float4 *col [[buffer(1)]],
                  constant Uniforms &u [[buffer(2)]]) {
    VOut o;
    o.position = u.mvp * float4(float3(pos[vid]), 1.0);
    o.color = col[vid];
    return o;
}

// Lines as screen-space quads, `width` pixels wide: 6 vertices per segment, one colour per segment.
constant float2 corners[6] = { float2(0, -1), float2(1, -1), float2(1, 1), float2(0, -1), float2(1, 1), float2(0, 1) };

vertex VOut lmain(uint vid [[vertex_id]],
                  const device packed_float3 *pos [[buffer(0)]],
                  const device float4 *col [[buffer(1)]],
                  constant Uniforms &u [[buffer(2)]]) {
    uint seg = vid / 6;
    float2 c = corners[vid % 6];
    float4 a = u.mvp * float4(float3(pos[seg * 2]), 1.0);
    float4 b = u.mvp * float4(float3(pos[seg * 2 + 1]), 1.0);
    // Clip against the near plane so the ends stay in front of the camera.
    const float n = 1e-4;
    if (a.w < n && b.w >= n) a = mix(a, b, (n - a.w) / (b.w - a.w));
    if (b.w < n && a.w >= n) b = mix(b, a, (n - b.w) / (a.w - b.w));
    float2 sa = a.xy / a.w * u.viewport * 0.5;
    float2 sb = b.xy / b.w * u.viewport * 0.5;
    float2 d = sb - sa;
    float len = length(d);
    float2 dir = len > 1e-5 ? d / len : float2(1, 0);
    float2 normal = float2(-dir.y, dir.x);
    float4 p = c.x > 0.5 ? b : a;
    float2 off = (normal * c.y + dir * (c.x > 0.5 ? 0.5 : -0.5)) * u.width * 0.5;
    p.xy += off / (u.viewport * 0.5) * p.w;
    // Below the floor (both ends): not drawn, so lower passes don't cover the ones above.
    bool hidden = (a.w < n && b.w < n) || (pos[seg * 2].z < u.floorZ && pos[seg * 2 + 1].z < u.floorZ);
    VOut o;
    o.position = hidden ? float4(0, 0, -2, 1) : p;
    o.color = col[seg];
    return o;
}

fragment float4 fmain(VOut in [[stage_in]]) { return in.color; }

// The simulated stock: a height field, drawn straight from its heights. Two triangles per square of the grid, then
// the four outer sides. Squares cut right through aren't drawn, so the grid shows through the hole.
struct StockUniforms { float4x4 mvp; float4 origin; float4 eye; uint2 size; float bottom; float top; };
struct StockOut { float4 position [[position]]; float3 world; };

constant uint2 square[6] = { uint2(0, 0), uint2(1, 0), uint2(1, 1), uint2(0, 0), uint2(1, 1), uint2(0, 1) };

vertex StockOut stockTop(uint vid [[vertex_id]], const device float *z [[buffer(0)]], constant StockUniforms &u [[buffer(2)]]) {
    uint cell = vid / 6;
    uint2 c = uint2(cell % (u.size.x - 1), cell / (u.size.x - 1));
    float through = u.bottom + 0.001;
    float highest = max(max(z[c.y * u.size.x + c.x], z[c.y * u.size.x + c.x + 1]), max(z[(c.y + 1) * u.size.x + c.x], z[(c.y + 1) * u.size.x + c.x + 1]));
    uint2 p = c + square[vid % 6];
    StockOut o;
    o.world = float3(u.origin.xy + float2(p) * u.origin.zw, max(z[p.y * u.size.x + p.x], u.bottom));
    o.position = highest <= through ? float4(0, 0, -2, 1) : u.mvp * float4(o.world, 1);
    return o;
}

vertex StockOut stockSide(uint vid [[vertex_id]], const device float *z [[buffer(0)]], constant StockUniforms &u [[buffer(2)]]) {
    uint i = vid / 6, w = u.size.x - 1, h = u.size.y - 1;
    uint2 q = square[vid % 6], p;
    if (i < w) p = uint2(i + q.x, 0);
    else if (i < 2 * w) p = uint2(i - w + q.x, h);
    else if (i < 2 * w + h) p = uint2(0, i - 2 * w + q.x);
    else p = uint2(w, i - 2 * w - h + q.x);
    StockOut o;
    o.world = float3(u.origin.xy + float2(p) * u.origin.zw, q.y == 0 ? u.bottom : max(z[p.y * u.size.x + p.x], u.bottom));
    o.position = u.mvp * float4(o.world, 1);
    return o;
}

fragment float4 stockColor(StockOut in [[stage_in]], constant StockUniforms &u [[buffer(2)]]) {
    float3 n = normalize(cross(dfdx(in.world), dfdy(in.world)));
    if (dot(n, u.eye.xyz - in.world) < 0) n = -n;
    float light = 0.42 + 0.58 * saturate(dot(n, normalize(float3(-0.45, -0.6, 1.0))));
    // Untouched top: darker. Cut faces: pale wood, darker the deeper they are.
    float depth = saturate((u.top - in.world.z) / max(u.top - u.bottom, 0.001));
    bool cut = in.world.z < u.top - 0.004;
    float3 c = cut ? mix(float3(0.86, 0.70, 0.47), float3(0.62, 0.45, 0.27), depth) : float3(0.50, 0.42, 0.32);
    return float4(c * light, 1);
}
"""

enum VizColor {
    static let feed = SIMD4<Float>(0x9a, 0x9a, 0x9a, 255) / 255
    static let rapid = SIMD4<Float>(0x4a, 0x4a, 0x4a, 255) / 255
    static let feedDone = SIMD4<Float>(0xc5, 0xa0, 0x59, 255) / 255
    static let rapidDone = SIMD4<Float>(0x6b, 0x5a, 0x35, 255) / 255
    static let grid = SIMD4<Float>(0x24, 0x24, 0x24, 255) / 255
    static let gridMajor = SIMD4<Float>(0x30, 0x30, 0x30, 255) / 255
    static let envelope = SIMD4<Float>(0x5a, 0x5a, 0x5a, 255) / 255
    static let tool = SIMD4<Float>(0xd8, 0xb6, 0x72, 255) / 255
    static let x = SIMD4<Float>(0xd9, 0x6b, 0x6b, 255) / 255
    static let y = SIMD4<Float>(0x7f, 0xbf, 0x6a, 255) / 255
    static let z = SIMD4<Float>(0x6a, 0x9f, 0xd9, 255) / 255
}

/// GPU buffers for one draw. Lines: two points and one colour per segment. Triangles: a point and
/// a colour per vertex.
private struct Mesh {
    var positions: MTLBuffer
    var colors: MTLBuffer
    /// Segments (lines) or vertices (triangles).
    var count: Int
    var lines: Bool
    var width: Float

    @MainActor init?(_ device: MTLDevice, _ pos: [SIMD3<Float>], _ col: [SIMD4<Float>], lines: Bool, width: Float = 1) {
        guard !pos.isEmpty else { return nil }
        // packed_float3 on the GPU: 12 bytes per point.
        var flat = [Float]()
        flat.reserveCapacity(pos.count * 3)
        for p in pos { flat += [p.x, p.y, p.z] }
        guard let pb = device.makeBuffer(bytes: flat, length: flat.count * 4, options: .storageModeShared),
            let cb = device.makeBuffer(bytes: col, length: col.count * MemoryLayout<SIMD4<Float>>.stride, options: .storageModeShared)
        else { return nil }
        positions = pb
        colors = cb
        count = lines ? pos.count / 2 : pos.count
        self.lines = lines
        self.width = width
    }
}

private struct Uniforms {
    var mvp: simd_float4x4
    var viewport: SIMD2<Float>
    var width: Float
    var floorZ: Float = -.infinity
}

private struct StockUniforms {
    var mvp: simd_float4x4
    /// x, y of the first point, and the distance between points.
    var origin: SIMD4<Float>
    var eye: SIMD4<Float>
    var size: SIMD2<UInt32>
    var bottom: Float
    var top: Float
}

@MainActor
final class ToolpathRenderer: NSObject, MTKViewDelegate {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let linePipeline: MTLRenderPipelineState
    private let triPipeline: MTLRenderPipelineState
    private let stockTopPipeline: MTLRenderPipelineState
    private let stockSidePipeline: MTLRenderPipelineState
    private let depth: MTLDepthStencilState
    private let background: MTLDepthStencilState
    weak var view: MTKView?

    var camera = OrbitCamera()
    private(set) var viewName: ViewName = .iso

    private var paths: Mesh?
    private var segLines: [Int32] = []
    private var segRapid: [Bool] = []
    private var doneCount = 0
    private var grid: [Mesh] = []
    private var envelope: Mesh?
    private var axes: Mesh?
    private var tool: Mesh?
    private var toolAt: SIMD3<Float>?
    /// The simulated stock; while there is one it's drawn instead of the toolpath.
    private var stock: (z: MTLBuffer, width: Int, height: Int, step: SIMD2<Double>, bounds: Bounds)?
    /// The bit's tip in the simulation's playback (drawn instead of the machine's).
    private var simTool: SIMD3<Float>?
    private var toolScale: Float = 1.2
    private var axesScale: Float = 1
    private var bounds: Bounds?
    /// The program's segments wholly below this Z aren't drawn (nil: all are).
    private(set) var floorZ: Double?

    /// What a view fits: the program plus work zero and its axes, so the gizmo stays on screen.
    private var fitBounds: Bounds? {
        guard var b = bounds else { return nil }
        if let s = stock?.bounds { b = Bounds(min: simd_min(b.min, s.min), max: simd_max(b.max, s.max)) }
        let a = Double(20 * axesScale)
        return Bounds(min: Vec3(Swift.min(b.min.x, 0), Swift.min(b.min.y, 0), Swift.min(b.min.z, 0)),
            max: Vec3(Swift.max(b.max.x, a), Swift.max(b.max.y, a), Swift.max(b.max.z, a)))
    }

    init?(device: MTLDevice, sampleCount: Int) {
        guard let queue = device.makeCommandQueue(),
            let library = try? device.makeLibrary(source: shaderSource, options: nil)
        else { return nil }
        func pipeline(_ vertex: String, _ fragment: String = "fmain") -> MTLRenderPipelineState? {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = library.makeFunction(name: fragment)
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            d.depthAttachmentPixelFormat = .depth32Float
            d.rasterSampleCount = sampleCount
            return try? device.makeRenderPipelineState(descriptor: d)
        }
        guard let lp = pipeline("lmain"), let tp = pipeline("vmain"),
            let st = pipeline("stockTop", "stockColor"), let ss = pipeline("stockSide", "stockColor")
        else { return nil }
        let ds = MTLDepthStencilDescriptor()
        ds.depthCompareFunction = .lessEqual
        ds.isDepthWriteEnabled = true
        guard let depth = device.makeDepthStencilState(descriptor: ds),
            let background = device.makeDepthStencilState(descriptor: MTLDepthStencilDescriptor())
        else { return nil }
        self.device = device
        self.queue = queue
        linePipeline = lp
        triPipeline = tp
        stockTopPipeline = st
        stockSidePipeline = ss
        self.depth = depth
        self.background = background
        super.init()
        axes = makeAxes()
        tool = makeTool()
        setGrid(nil)
        camera.fit(nil, .iso)
    }

    func redraw() { view?.needsDisplay = true }

    // MARK: Content

    /// Draw `segments` (nil clears it) and fit the view to `bounds`.
    func setProgram(_ segments: [Segment]?, bounds: Bounds?) {
        paths = nil
        doneCount = 0
        self.bounds = bounds
        segLines = []
        segRapid = []
        if let segments, !segments.isEmpty {
            var pos = [SIMD3<Float>]()
            var col = [SIMD4<Float>]()
            pos.reserveCapacity(segments.count * 2)
            col.reserveCapacity(segments.count)
            segLines.reserveCapacity(segments.count)
            segRapid.reserveCapacity(segments.count)
            for s in segments {
                let rapid = s.type == .rapid
                pos.append(SIMD3<Float>(s.from))
                pos.append(SIMD3<Float>(s.to))
                col.append(rapid ? VizColor.rapid : VizColor.feed)
                segLines.append(Int32(clamping: s.line))
                segRapid.append(rapid)
            }
            paths = Mesh(device, pos, col, lines: true, width: 1.6)
        }
        setGrid(bounds)
        let diag: Float = bounds.map { Float(simd_length($0.max - $0.min)) } ?? 100
        toolScale = max(diag / 60, 1.2)
        axesScale = max(diag / 120, 0.5)
        setView(viewName)
    }

    /// Colour every segment from source lines ≤ `line` as cut (-1: none).
    func setProgress(_ line: Int) {
        guard let paths else { return }
        // Segments are in source order: find the first past `line`.
        var lo = 0, hi = segLines.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if Int(segLines[mid]) <= line { lo = mid + 1 } else { hi = mid }
        }
        let target = lo
        guard target != doneCount else { return }
        let done = target > doneCount
        let colors = paths.colors.contents().bindMemory(to: SIMD4<Float>.self, capacity: paths.count)
        for i in min(target, doneCount)..<max(target, doneCount) {
            colors[i] = segRapid[i] ? (done ? VizColor.rapidDone : VizColor.rapid) : (done ? VizColor.feedDone : VizColor.feed)
        }
        doneCount = target
        redraw()
    }

    /// Hide the program below `z` (nil shows it all).
    func setFloor(_ z: Double?) {
        guard z != floorZ else { return }
        floorZ = z
        redraw()
    }

    /// Show the simulated stock (nil: the toolpath). A newly shown stock is fitted into the view.
    func setStock(_ f: StockField?) {
        let had = stock?.bounds
        stock = f.flatMap { f in
            device.makeBuffer(bytes: f.z, length: f.z.count * MemoryLayout<Float>.stride, options: .storageModeShared)
                .map { ($0, f.width, f.height, f.step, f.bounds) }
        }
        if let b = stock?.bounds, b != had { setView(viewName) }
        redraw()
    }

    func setSimTool(_ p: Vec3?) {
        simTool = p.map { SIMD3<Float>($0) }
        redraw()
    }

    func setTool(_ p: Vec3?) {
        let new = p.map { SIMD3<Float>($0) }
        guard new != toolAt else { return }
        toolAt = new
        redraw()
    }

    func setEnvelope(_ b: Bounds?) {
        envelope = b.flatMap { box($0, VizColor.envelope) }
        redraw()
    }

    func setView(_ v: ViewName) {
        viewName = v
        camera.fit(fitBounds, v)
        redraw()
    }

    // MARK: Geometry

    private func setGrid(_ b: Bounds?) {
        let b = b ?? Bounds(min: .zero, max: Vec3(100, 100, 0))
        let ext = max(b.max.x - b.min.x, b.max.y - b.min.y, 50)
        let step: Double = ext > 1500 ? 100 : ext > 300 ? 50 : 10
        let pad = step * 2
        let x0 = ((min(b.min.x, 0) - pad) / step).rounded(.down) * step
        let x1 = ((max(b.max.x, 0) + pad) / step).rounded(.up) * step
        let y0 = ((min(b.min.y, 0) - pad) / step).rounded(.down) * step
        let y1 = ((max(b.max.y, 0) + pad) / step).rounded(.up) * step
        var minor = [SIMD3<Float>](), major = [SIMD3<Float>]()
        let z: Float = -0.01
        func isMajor(_ v: Double) -> Bool { abs((v / (step * 5)).rounded() * step * 5 - v) < 1e-6 }
        for x in stride(from: x0, through: x1, by: step) {
            let l = [SIMD3<Float>(Float(x), Float(y0), z), SIMD3<Float>(Float(x), Float(y1), z)]
            if isMajor(x) { major += l } else { minor += l }
        }
        for y in stride(from: y0, through: y1, by: step) {
            let l = [SIMD3<Float>(Float(x0), Float(y), z), SIMD3<Float>(Float(x1), Float(y), z)]
            if isMajor(y) { major += l } else { minor += l }
        }
        grid = [
            Mesh(device, minor, Array(repeating: VizColor.grid, count: minor.count / 2), lines: true, width: 1),
            Mesh(device, major, Array(repeating: VizColor.gridMajor, count: major.count / 2), lines: true, width: 1),
        ].compactMap { $0 }
    }

    private func box(_ b: Bounds, _ c: SIMD4<Float>) -> Mesh? {
        let lo = SIMD3<Float>(b.min), hi = SIMD3<Float>(b.max)
        func p(_ i: Int) -> SIMD3<Float> { SIMD3(i & 1 == 0 ? lo.x : hi.x, i & 2 == 0 ? lo.y : hi.y, i & 4 == 0 ? lo.z : hi.z) }
        let edges = [(0, 1), (2, 3), (4, 5), (6, 7), (0, 2), (1, 3), (4, 6), (5, 7), (0, 4), (1, 5), (2, 6), (3, 7)]
        let pos = edges.flatMap { [p($0.0), p($0.1)] }
        return Mesh(device, pos, Array(repeating: c, count: edges.count), lines: true, width: 1.2)
    }

    private func makeAxes() -> Mesh? {
        let pos: [SIMD3<Float>] = [.zero, SIMD3(20, 0, 0), .zero, SIMD3(0, 20, 0), .zero, SIMD3(0, 0, 20)]
        return Mesh(device, pos, [VizColor.x, VizColor.y, VizColor.z], lines: true, width: 2.5)
    }

    /// A cone with its tip at the origin, 4 tall and 1 in radius, pointing down.
    private func makeTool() -> Mesh? {
        let n = 24
        var pos = [SIMD3<Float>]()
        var col = [SIMD4<Float>]()
        for i in 0..<n {
            let a0 = Float(i) / Float(n) * 2 * .pi, a1 = Float(i + 1) / Float(n) * 2 * .pi
            let r0 = SIMD3<Float>(cos(a0), sin(a0), 4), r1 = SIMD3<Float>(cos(a1), sin(a1), 4)
            // Side, shaded by which way it faces so the cone reads as 3D.
            let shade = 0.55 + 0.45 * (0.5 + 0.5 * cos((a0 + a1) / 2 - 2.2))
            pos += [.zero, r0, r1]
            col += Array(repeating: SIMD4(VizColor.tool.x * shade, VizColor.tool.y * shade, VizColor.tool.z * shade, 1), count: 3)
            pos += [SIMD3(0, 0, 4), r1, r0]
            col += Array(repeating: VizColor.tool, count: 3)
        }
        return Mesh(device, pos, col, lines: false)
    }

    // MARK: Drawing

    nonisolated func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        MainActor.assumeIsolated {
            let first = camera.aspect == 1
            camera.aspect = Float(max(size.width, 1) / max(size.height, 1))
            if first { camera.fit(fitBounds, viewName) }
            view.needsDisplay = true
        }
    }

    nonisolated func draw(in view: MTKView) {
        MainActor.assumeIsolated { render(view) }
    }

    private func render(_ view: MTKView) {
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
            let cmd = queue.makeCommandBuffer()
        else { return }
        let size = SIMD2<Float>(Float(view.drawableSize.width), Float(view.drawableSize.height))
        encode(cmd, pass, size: size, scale: Float(view.window?.backingScaleFactor ?? 2))
        cmd.present(drawable)
        cmd.commit()
    }

    private func encode(_ cmd: MTLCommandBuffer, _ pass: MTLRenderPassDescriptor, size: SIMD2<Float>, scale: Float) {
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }
        let vp = camera.projection * camera.view

        func draw(_ m: Mesh?, _ model: simd_float4x4 = matrix_identity_float4x4, range: Range<Int>? = nil, floor: Double? = nil) {
            guard let m else { return }
            let r = range ?? 0..<m.count
            guard !r.isEmpty else { return }
            var u = Uniforms(mvp: vp * model, viewport: size, width: m.width * scale, floorZ: floor.map(Float.init) ?? -.infinity)
            enc.setRenderPipelineState(m.lines ? linePipeline : triPipeline)
            enc.setVertexBuffer(m.positions, offset: 0, index: 0)
            enc.setVertexBuffer(m.colors, offset: 0, index: 1)
            enc.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 2)
            let per = m.lines ? 6 : 1
            enc.drawPrimitives(type: .triangle, vertexStart: r.lowerBound * per, vertexCount: r.count * per)
        }

        // The grid is the floor: drawn first, without depth, so nothing fights with it.
        enc.setDepthStencilState(background)
        grid.forEach { draw($0) }
        enc.setDepthStencilState(depth)
        draw(envelope)
        if let s = stock {
            let b = s.bounds
            var u = StockUniforms(
                mvp: vp, origin: SIMD4(Float(b.min.x), Float(b.min.y), Float(s.step.x), Float(s.step.y)), eye: SIMD4(camera.eye, 1),
                size: SIMD2(UInt32(s.width), UInt32(s.height)), bottom: Float(b.min.z), top: Float(b.max.z))
            enc.setVertexBuffer(s.z, offset: 0, index: 0)
            enc.setVertexBytes(&u, length: MemoryLayout<StockUniforms>.stride, index: 2)
            enc.setFragmentBytes(&u, length: MemoryLayout<StockUniforms>.stride, index: 2)
            enc.setRenderPipelineState(stockTopPipeline)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: (s.width - 1) * (s.height - 1) * 6)
            enc.setRenderPipelineState(stockSidePipeline)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: (s.width - 1 + s.height - 1) * 2 * 6)
        } else if let paths {
            // What's still to cut, then what's been cut on top of it, so later, deeper passes over the same place
            // never hide the gold.
            let done = min(doneCount, paths.count)
            draw(paths, range: done..<paths.count, floor: floorZ)
            enc.setDepthStencilState(background)
            draw(paths, range: 0..<done, floor: floorZ)
            enc.setDepthStencilState(depth)
        }
        draw(axes, scaleMatrix(axesScale))
        if let t = simTool ?? toolAt { draw(tool, translate(t) * scaleMatrix(toolScale)) }
        enc.endEncoding()
    }

    /// Render offscreen (for tests): BGRA bytes, `width` × `height`, rows top first.
    func snapshot(width: Int, height: Int, sampleCount: Int) -> [UInt8]? {
        func texture(_ format: MTLPixelFormat, _ samples: Int, _ usage: MTLTextureUsage) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            d.textureType = samples > 1 ? .type2DMultisample : .type2D
            d.sampleCount = samples
            d.usage = usage
            d.storageMode = samples > 1 || format == .depth32Float ? .private : .shared
            return device.makeTexture(descriptor: d)
        }
        guard let color = texture(.bgra8Unorm, sampleCount, .renderTarget), let resolve = texture(.bgra8Unorm, 1, [.renderTarget, .shaderRead]),
            let depthTex = texture(.depth32Float, sampleCount, .renderTarget), let cmd = queue.makeCommandBuffer()
        else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = sampleCount > 1 ? color : resolve
        if sampleCount > 1 { pass.colorAttachments[0].resolveTexture = resolve }
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = sampleCount > 1 ? .multisampleResolve : .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.depthAttachment.texture = depthTex
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        camera.aspect = Float(width) / Float(height)
        camera.fit(fitBounds, viewName)
        encode(cmd, pass, size: SIMD2(Float(width), Float(height)), scale: 1)
        cmd.commit()
        cmd.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        resolve.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return bytes
    }
}

private func scaleMatrix(_ s: Float) -> simd_float4x4 { simd_float4x4(diagonal: SIMD4(s, s, s, 1)) }

private func translate(_ t: SIMD3<Float>) -> simd_float4x4 {
    var m = matrix_identity_float4x4
    m.columns.3 = SIMD4(t, 1)
    return m
}

/// The MTKView: draws on demand, and turns the mouse and trackpad into camera moves.
final class ToolpathMTKView: MTKView {
    var renderer: ToolpathRenderer?

    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDragged(with e: NSEvent) {
        guard let r = renderer else { return }
        if e.modifierFlags.contains(.option) || e.modifierFlags.contains(.shift) {
            r.camera.pan(dx: Float(e.deltaX), dy: Float(e.deltaY), height: Float(bounds.height))
        } else {
            r.camera.orbit(dx: Float(e.deltaX), dy: Float(e.deltaY))
        }
        r.redraw()
    }

    override func rightMouseDragged(with e: NSEvent) { pan(e) }
    override func otherMouseDragged(with e: NSEvent) { pan(e) }

    private func pan(_ e: NSEvent) {
        guard let r = renderer else { return }
        r.camera.pan(dx: Float(e.deltaX), dy: Float(e.deltaY), height: Float(bounds.height))
        r.redraw()
    }

    override func scrollWheel(with e: NSEvent) {
        guard let r = renderer else { return }
        let dy = Float(e.hasPreciseScrollingDeltas ? e.scrollingDeltaY : e.scrollingDeltaY * 10)
        r.camera.zoom(exp(-dy * 0.005))
        r.redraw()
    }

    override func magnify(with e: NSEvent) {
        guard let r = renderer else { return }
        r.camera.zoom(1 / max(0.2, 1 + Float(e.magnification)))
        r.redraw()
    }

    override func mouseUp(with e: NSEvent) {
        if e.clickCount == 2, let r = renderer { r.setView(r.viewName) }
    }
}
