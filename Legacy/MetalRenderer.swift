import Foundation
import Metal
import MetalKit
import QuartzCore
import UIKit
import simd

// MARK: - 数据模型

struct SurfaceInput: Identifiable {
    let id: UUID
    let expr: String
    let colorHex: String
    var visible: Bool
    let compiled: Expr3D
}

struct PlotSettings {
    var resolution: Int = 96          // 每边采样点数 (仅在重建几何时使用)
    var xMin: Double = -5
    var xMax: Double = 5
    var yMin: Double = -5
    var yMax: Double = 5
    var autoFitHeight: Bool = true
    var showGrid: Bool = true
    var ambient: Float = 0.34
}

// MARK: - 顶点 / Uniform

/// 三个 SIMD4 字段，48 字节，与 Metal 的 Vert 结构体严格一一对应
private struct SurfaceVertex {
    var position: SIMD4<Float>
    var normal: SIMD4<Float>
    var color: SIMD4<Float>
}

private struct Uniforms {
    var mvp: matrix_float4x4
    var eye: SIMD4<Float>
    var lightDir: SIMD4<Float>
    var ambient: Float
    var pad0: Float = 0
    var pad1: Float = 0
    var pad2: Float = 0
}

// MARK: - 矩阵工具 (纯 simd, 无 Accelerate 依赖)

private func matLookAt(eye: SIMD3<Float>, target: SIMD3<Float>, up: SIMD3<Float>) -> matrix_float4x4 {
    let z = normalize(eye - target)
    let x = normalize(cross(up, z))
    let y = cross(z, x)
    var m = matrix_float4x4()
    m.columns.0 = SIMD4<Float>(x.x, y.x, z.x, 0)
    m.columns.1 = SIMD4<Float>(x.y, y.y, z.y, 0)
    m.columns.2 = SIMD4<Float>(x.z, y.z, z.z, 0)
    m.columns.3 = SIMD4<Float>(-dot(x, eye), -dot(y, eye), -dot(z, eye), 1)
    return m
}

private func matPerspective(fovy: Float, aspect: Float, near: Float, far: Float) -> matrix_float4x4 {
    let f = 1.0 / tan(fovy * 0.5)
    var m = matrix_float4x4()
    m.columns.0 = SIMD4<Float>(f / max(aspect, 0.05), 0, 0, 0)
    m.columns.1 = SIMD4<Float>(0, f, 0, 0)
    m.columns.2 = SIMD4<Float>(0, 0, far / (near - far), -1)
    m.columns.3 = SIMD4<Float>(0, 0, far * near / (near - far), 0)
    return m
}

// MARK: - 渲染器

/// 性能与稳定性要点：
/// 1. 曲面顶点/法线/颜色只在表达式或设置变化时重建，写入独立 MTLBuffer；
/// 2. 拖动旋转、捏合缩放时只更新三缓冲 Uniforms（112 字节），不分配内存、不重算几何；
/// 3. 无索引缓冲、无 MTLVertexDescriptor：着色器按 vertex_id 直接读 buffer(0)，
///    彻底规避 A11 驱动在索引偏移/顶点属性映射上的 hang；
/// 4. 所有手势直接改相机标量，不经过 SwiftUI @State，故绝不触发界面重组。
final class MetalRenderer: NSObject, MTKViewDelegate {

    // 相机状态（纯值，手势直接改，零开销）
    var yaw: Float = 0.72
    var pitch: Float = 0.48
    var distance: Float = 17.0
    var panX: Float = 0.0
    var panZ: Float = 0.0

    var settings = PlotSettings()
    var surfaces: [SurfaceInput] = []
    var diagInfo = ""

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let view: MTKView
    private let pipelineSurface: MTLRenderPipelineState
    private let pipelineLine: MTLRenderPipelineState
    private let depthState: MTLDepthStencilState
    private let depthStateLine: MTLDepthStencilState
    private let uniformBuffer: MTLBuffer      // 三缓冲轮转，避免 CPU/GPU 竞争
    private var uniformSlot = 0

    // 几何缓存（拖动时完全不动）
    private var surfaceDraws: [(buffer: MTLBuffer, vertexCount: Int)] = []
    private var lineVertexBuffer: MTLBuffer?
    private var lineVertexCount = 0
    private var rebuilding = false

    // 快照回调
    var snapshotHandler: ((UIImage?) -> Void)?

    /// 内嵌着色器源码：即使打包的 default.metallib 在真机上加载失败也能正常渲染
    private static let embeddedShader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Vert {
        float4 position;
        float4 normal;
        float4 color;
    };
    struct Uniforms {
        float4x4 mvp;
        float4 eye;
        float4 lightDir;
        float ambient;
        float _pad0;
        float _pad1;
        float _pad2;
    };
    struct VertexOut {
        float4 position [[position]];
        float3 normal;
        float3 worldPos;
        float4 color;
    };
    vertex VertexOut vs_main(constant Vert* verts [[buffer(0)]],
                             uint vid [[vertex_id]],
                             constant Uniforms& u [[buffer(1)]]) {
        Vert v = verts[vid];
        VertexOut o;
        o.position = u.mvp * float4(v.position.xyz, 1.0);
        o.normal   = v.normal.xyz;
        o.worldPos = v.position.xyz;
        o.color    = v.color;
        return o;
    }
    fragment float4 fs_surface(VertexOut in [[stage_in]],
                               constant Uniforms& u [[buffer(1)]]) {
        float3 N = normalize(in.normal);
        float3 V = normalize(u.eye.xyz - in.worldPos);
        if (dot(N, V) < 0.0) N = -N;
        float3 L = normalize(u.lightDir.xyz);
        float3 H = normalize(L + V);
        float diff = max(dot(N, L), 0.0);
        float spec = pow(max(dot(N, H), 0.0), 24.0) * 0.28;
        float rim  = pow(1.0 - max(dot(N, V), 0.0), 3.0) * 0.14;
        float3 c   = in.color.rgb * (u.ambient + diff * 0.76) + float3(spec + rim);
        return float4(c, 1.0);
    }
    fragment float4 fs_line(VertexOut in [[stage_in]]) {
        return float4(in.color.rgb, 1.0);
    }
    """

    private static func fail(_ code: Int, _ msg: String) -> NSError {
        NSError(domain: "FunctionPlotter3D", code: code,
                userInfo: [NSLocalizedDescriptionKey: msg])
    }

    init(view: MTKView) throws {
        guard let dev = MTLCreateSystemDefaultDevice() else {
            throw Self.fail(1, "此设备不支持 Metal")
        }
        guard let queue = dev.makeCommandQueue() else {
            throw Self.fail(2, "无法创建图形队列")
        }
        self.device = dev
        self.commandQueue = queue
        self.view = view

        view.device = dev
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.clearColor = MTLClearColor(red: 0.97, green: 0.98, blue: 1.0, alpha: 1.0)
        view.autoResizeDrawable = true
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.sampleCount = 1

        let lib: MTLLibrary
        if let def = dev.makeDefaultLibrary(),
           def.makeFunction(name: "vs_main") != nil,
           def.makeFunction(name: "fs_surface") != nil,
           def.makeFunction(name: "fs_line") != nil {
            lib = def
        } else if let embed = try? dev.makeLibrary(source: Self.embeddedShader, options: nil) {
            lib = embed
        } else {
            throw Self.fail(3, "着色器加载失败")
        }
        guard let vs = lib.makeFunction(name: "vs_main"),
              let fsS = lib.makeFunction(name: "fs_surface"),
              let fsL = lib.makeFunction(name: "fs_line") else {
            throw Self.fail(4, "着色器函数缺失")
        }

        let pipeDesc = MTLRenderPipelineDescriptor()
        pipeDesc.vertexFunction = vs
        pipeDesc.fragmentFunction = fsS
        pipeDesc.colorAttachments[0].pixelFormat = view.colorPixelFormat
        pipeDesc.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        #if compiler(>=6.0)
        pipeDesc.rasterSampleCount = 1
        #else
        pipeDesc.sampleCount = 1
        #endif
        pipelineSurface = try dev.makeRenderPipelineState(descriptor: pipeDesc)
        pipeDesc.fragmentFunction = fsL
        pipelineLine = try dev.makeRenderPipelineState(descriptor: pipeDesc)

        let d = MTLDepthStencilDescriptor()
        d.depthCompareFunction = .lessEqual
        let dl = MTLDepthStencilDescriptor()
        dl.depthCompareFunction = .lessEqual
        #if compiler(>=6.0)
        d.isDepthWriteEnabled = true
        dl.isDepthWriteEnabled = false
        #else
        d.depthWriteEnabled = true
        dl.depthWriteEnabled = false
        #endif
        guard let ds = dev.makeDepthStencilState(descriptor: d),
              let dsl = dev.makeDepthStencilState(descriptor: dl),
              let ub = dev.makeBuffer(length: 256 * 3, options: .storageModeShared) else {
            throw Self.fail(5, "无法创建渲染状态")
        }
        depthState = ds
        depthStateLine = dsl
        uniformBuffer = ub
        super.init()
        view.delegate = self
        rebuildGeometry()
        // 视图刚创建时尺寸尚未确定，等布局完成后再补一帧，避免首帧空白
        DispatchQueue.main.async { [weak self] in self?.requestDraw() }
    }

    func requestDraw() { view.setNeedsDisplay() }

    /// 安全创建几何缓冲：先分配 CPU 可写缓冲，再显式拷贝。
    /// 避免部分 A11 / iOS 16 设备在 newBufferWithBytes + storageModePrivate 上驱动内部空指针崩溃。
    private func makeGeometryBuffer<T>(from values: [T]) -> MTLBuffer? {
        let byteCount = values.count * MemoryLayout<T>.stride
        guard byteCount > 0,
              let buf = device.makeBuffer(length: byteCount, options: .storageModeShared) else { return nil }
        let dst = buf.contents()
        values.withUnsafeBytes { src in
            guard let base = src.baseAddress else { return }
            dst.copyMemory(from: base, byteCount: byteCount)
        }
        return buf
    }

    // MARK: - 几何重建（仅在函数/设置变化时调用，绝不在拖动时调用）

    func rebuildGeometry() {
        guard !rebuilding else { return }
        rebuilding = true
        defer { rebuilding = false }

        let n = max(24, min(160, settings.resolution))
        var x0 = settings.xMin, x1 = settings.xMax
        var y0 = settings.yMin, y1 = settings.yMax
        if !x0.isFinite || !x1.isFinite || !y0.isFinite || !y1.isFinite ||
           x1 - x0 < 1e-4 || y1 - y0 < 1e-4 {
            x0 = -5; x1 = 5; y0 = -5; y1 = 5
        }
        let dx = (x1 - x0) / Double(n - 1)
        let dy = (y1 - y0) / Double(n - 1)
        let count = n * n

        let active = surfaces.filter { $0.visible }
        var zGrid: [[Double]] = []
        var zMin = Double.infinity, zMax = -Double.infinity
        for s in active {
            var grid = [Double](repeating: 0, count: count)
            for j in 0..<n {
                let y = y0 + Double(j) * dy
                for i in 0..<n {
                    let x = x0 + Double(i) * dx
                    var z = s.compiled.eval(x, y)
                    if !z.isFinite { z = 0 }
                    grid[j * n + i] = z
                    if z < zMin { zMin = z }
                    if z > zMax { zMax = z }
                }
            }
            zGrid.append(grid)
        }
        let validZ = zMin.isFinite && zMax.isFinite && zMax >= zMin
        let zSpan = validZ ? max(zMax - zMin, 1e-6) : 2.0
        let heightScale: Double = settings.autoFitHeight ? 2.8 : 1.0
        let scale = heightScale / (settings.autoFitHeight ? zSpan : 3.0)
        let zMid = (settings.autoFitHeight && validZ) ? (zMin + zMax) * 0.5 : 0.0
        let toY: (Double) -> Float = { v in
            let t = (v - zMid) * scale
            if !t.isFinite { return 0 }
            return Float(max(-6.0, min(6.0, t)))
        }

        var newDraws: [(buffer: MTLBuffer, vertexCount: Int)] = []
        for (si, s) in active.enumerated() {
            let grid = zGrid[si]
            let col = colorFromHex(s.colorHex)
            var verts: [SurfaceVertex] = []
            verts.reserveCapacity((n - 1) * (n - 1) * 6)

            // 先算网格顶点高度与法线
            var px = [Float](repeating: 0, count: count)
            var py = [Float](repeating: 0, count: count)
            var pz = [Float](repeating: 0, count: count)
            var nx = [Float](repeating: 0, count: count)
            var ny = [Float](repeating: 0, count: count)
            var nz = [Float](repeating: 0, count: count)
            for j in 0..<n {
                for i in 0..<n {
                    let k = j * n + i
                    px[k] = Float(x0 + Double(i) * dx)
                    py[k] = toY(grid[k])
                    pz[k] = Float(y0 + Double(j) * dy)
                    let hl = toY(grid[j * n + max(i - 1, 0)])
                    let hr = toY(grid[j * n + min(i + 1, n - 1)])
                    let hd = toY(grid[max(j - 1, 0) * n + i])
                    let hu = toY(grid[min(j + 1, n - 1) * n + i])
                    let tx = SIMD3<Float>(Float(dx * 2), hr - hl, 0)
                    let tz = SIMD3<Float>(0, hu - hd, Float(dy * 2))
                    var norm = cross(tz, tx)
                    let len = length(norm)
                    norm = len > 1e-6 ? norm / len : SIMD3<Float>(0, 1, 0)
                    nx[k] = norm.x; ny[k] = norm.y; nz[k] = norm.z
                }
            }
            // 非索引三角形列表（每格两三角形），彻底消除索引缓冲偏移问题
            for j in 0..<(n - 1) {
                for i in 0..<(n - 1) {
                    let a = j * n + i
                    let b = a + 1
                    let c = a + n
                    let d = c + 1
                    for k in [a, c, b, b, c, d] {
                        verts.append(SurfaceVertex(
                            position: SIMD4<Float>(px[k], py[k], pz[k], 0),
                            normal: SIMD4<Float>(nx[k], ny[k], nz[k], 0),
                            color: col))
                    }
                }
            }
            if let buf = makeGeometryBuffer(from: verts) {
                newDraws.append((buf, verts.count))
            }
        }
        surfaceDraws = newDraws

        // 网格 + 坐标轴（线段列表）
        var lines: [SurfaceVertex] = []
        var axisLen = Float(max(max(abs(x1), abs(x0)), max(abs(y1), abs(y0)), 6.0))
        if !axisLen.isFinite { axisLen = 6 }
        let nrm = SIMD4<Float>(0, 1, 0, 0)
        if settings.showGrid {
            let gc = SIMD4<Float>(0.62, 0.67, 0.76, 0.34)
            let step: Float = axisLen <= 6.1 ? 1.0 : 2.0
            var v = -axisLen
            var guardCount = 0
            while v <= axisLen + 0.001 && guardCount < 256 {
                lines.append(SurfaceVertex(position: SIMD4<Float>(v, 0, -axisLen, 0), normal: nrm, color: gc))
                lines.append(SurfaceVertex(position: SIMD4<Float>(v, 0,  axisLen, 0), normal: nrm, color: gc))
                lines.append(SurfaceVertex(position: SIMD4<Float>(-axisLen, 0, v, 0), normal: nrm, color: gc))
                lines.append(SurfaceVertex(position: SIMD4<Float>( axisLen, 0, v, 0), normal: nrm, color: gc))
                v += step
                guardCount += 1
            }
        }
        let ax: [(SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)] = [
            (SIMD4<Float>(-axisLen, 0, 0, 0), SIMD4<Float>(axisLen, 0, 0, 0), SIMD4<Float>(0.88, 0.20, 0.24, 0.92)),
            (SIMD4<Float>(0, -3.2, 0, 0),     SIMD4<Float>(0, 3.2, 0, 0),     SIMD4<Float>(0.16, 0.68, 0.30, 0.92)),
            (SIMD4<Float>(0, 0, -axisLen, 0), SIMD4<Float>(0, 0, axisLen, 0), SIMD4<Float>(0.18, 0.36, 0.92, 0.92))
        ]
        for (a, b, c) in ax {
            lines.append(SurfaceVertex(position: a, normal: nrm, color: c))
            lines.append(SurfaceVertex(position: b, normal: nrm, color: c))
        }
        lineVertexCount = lines.count
        lineVertexBuffer = makeGeometryBuffer(from: lines)

        let triCount = newDraws.reduce(0) { $0 + $1.vertexCount / 3 }
        diagInfo = "\(newDraws.count) 个曲面 · \(triCount) 个三角面"
        requestDraw()
    }

    // MARK: - 每帧绘制（只写 uniform，不改几何）

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        requestDraw()
    }

    func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable,
              let passDesc = view.currentRenderPassDescriptor else { return }
        let aspect = Float(view.drawableSize.width / max(view.drawableSize.height, 1))

        let target = SIMD3<Float>(panX, 0, panZ)
        let cp = cos(pitch), sp = sin(pitch)
        let eye = target + SIMD3<Float>(
            distance * cp * sin(yaw),
            distance * sp,
            distance * cp * cos(yaw))
        let proj = matPerspective(fovy: 0.82, aspect: aspect, near: 0.1, far: 200)
        let viewM = matLookAt(eye: eye, target: target, up: SIMD3<Float>(0, 1, 0))
        var u = Uniforms(mvp: proj * viewM,
                         eye: SIMD4<Float>(eye.x, eye.y, eye.z, 0),
                         lightDir: SIMD4<Float>(0.45, 0.82, 0.35, 0),
                         ambient: settings.ambient)

        uniformSlot = (uniformSlot + 1) % 3
        let base = uniformSlot * 256
        uniformBuffer.contents().advanced(by: base).copyMemory(from: &u, byteCount: MemoryLayout<Uniforms>.stride)

        guard let cmd = commandQueue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: passDesc) else { return }
        enc.setCullMode(.none)
        enc.setVertexBuffer(uniformBuffer, offset: base, index: 1)
        enc.setFragmentBuffer(uniformBuffer, offset: base, index: 1)

        enc.setRenderPipelineState(pipelineLine)
        enc.setDepthStencilState(depthStateLine)
        if let lb = lineVertexBuffer, lineVertexCount > 0 {
            enc.setVertexBuffer(lb, offset: 0, index: 0)
            enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: lineVertexCount)
        }

        enc.setRenderPipelineState(pipelineSurface)
        enc.setDepthStencilState(depthState)
        for d in surfaceDraws where d.vertexCount > 0 {
            enc.setVertexBuffer(d.buffer, offset: 0, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: d.vertexCount)
        }
        enc.endEncoding()
        cmd.present(drawable)

        if let handler = snapshotHandler {
            snapshotHandler = nil
            cmd.waitUntilCompleted()
            handler(makeImage(from: drawable.texture))
        }
    }

    // 导出 PNG：从当前 drawable 纹理读取像素
    private func makeImage(from texture: MTLTexture) -> UIImage? {
        let w = texture.width, h = texture.height
        let bpr = w * 4
        let raw = UnsafeMutableRawPointer.allocate(byteCount: bpr * h, alignment: 64)
        defer { raw.deallocate() }
        guard texture.sampleCount == 1 else { return nil }
        do {
            try texture.getBytes(raw, bytesPerRow: bpr,
                                 from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        } catch { return nil }
        let ptr = raw.assumingMemoryBound(to: UInt8.self)
        for i in stride(from: 0, to: bpr * h, by: 4) {
            let b = ptr[i], r = ptr[i + 2]
            ptr[i] = r; ptr[i + 2] = b
        }
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: raw, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: bpr, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let cg = ctx.makeImage() else { return nil }
        return UIImage(cgImage: cg)
    }

    private func colorFromHex(_ hex: String) -> SIMD4<Float> {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard s.count == 6, let v = UInt32(s, radix: 16) else {
            return SIMD4<Float>(0.2, 0.5, 0.95, 1.0)
        }
        return SIMD4<Float>(Float((v >> 16) & 255) / 255,
                            Float((v >> 8) & 255) / 255,
                            Float(v & 255) / 255, 1.0)
    }
}
