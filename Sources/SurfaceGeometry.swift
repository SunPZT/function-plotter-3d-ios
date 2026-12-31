import Foundation
import SwiftUI
import CoreGraphics
import simd

// MARK: - 相机

struct Camera3D {
    var yaw: Float = 0.72
    var pitch: Float = 0.48
    var distance: Float = 17.0
    var panX: Float = 0.0
    var panZ: Float = 0.0

    static let `default` = Camera3D()

    var eye: SIMD3<Float> {
        let cp = cos(pitch), sp = sin(pitch)
        return SIMD3<Float>(panX + distance * cp * sin(yaw),
                            distance * sp,
                            panZ + distance * cp * cos(yaw))
    }
    var target: SIMD3<Float> { SIMD3<Float>(panX, 0, panZ) }
}

// MARK: - 几何缓存（表达式或设置变化时算一次，拖动时完全不动）

struct Vec3 {
    var x: Float, y: Float, z: Float
}

/// 用一个四边形代替两个三角形：Path 段数减半，且消除对角线接缝
struct SurfaceQuad {
    var a: Int, b: Int, c: Int, d: Int    // 逆时针：左上、右上、右下、左下
    var band: Int                          // 0..<shadeBands 光照档位
    var cx: Float, cy: Float, cz: Float    // 面中心（深度排序备用）
}

struct SurfaceMesh {
    let id: UUID
    let bandRGB: [RGB]
    let verts: [Vec3]
    let quads: [SurfaceQuad]
    let center: SIMD3<Float>
    let level: Int                         // 0 = 精细, 1 = 拖动快速档
}

// MARK: - 投影结果

struct ProjectedLine {
    let path: Path
    let color: Color
    let width: CGFloat
}

struct ProjectedSurface {
    let paths: [(color: Color, path: Path)]
    let depth: Float
}

struct ProjectedScene {
    let lines: [ProjectedLine]
    let surfaces: [ProjectedSurface]
    let quadCount: Int
}

// MARK: - 几何与投影引擎

enum SurfaceGeometry {
    /// 光照档位：8 档过渡，避免 4 档时明显的阶梯色带
    static let shadeBands = 8

    /// 粗采样估算所有曲面的 z 范围，避免主线程做全精度二次扫描
    static func scanHeightRange(exprs: [Expr3D], settings: PlotSettings) -> (mid: Double, scale: Double) {
        let n = 20
        let x0 = settings.xMin, x1 = settings.xMax
        let y0 = settings.yMin, y1 = settings.yMax
        let dx = (x1 - x0) / Double(n - 1)
        let dy = (y1 - y0) / Double(n - 1)
        var zMin = Double.infinity, zMax = -Double.infinity
        for expr in exprs {
            for j in 0..<n {
                let y = y0 + Double(j) * dy
                for i in 0..<n {
                    let z = expr.eval(x0 + Double(i) * dx, y)
                    if z.isFinite {
                        if z < zMin { zMin = z }
                        if z > zMax { zMax = z }
                    }
                }
            }
        }
        let valid = zMin.isFinite && zMax.isFinite && zMax >= zMin
        let span = valid ? max(zMax - zMin, 1e-6) : 2.0
        let scale = (settings.autoFitHeight ? 2.8 : 1.0) / (settings.autoFitHeight ? span : 3.0)
        let mid = (settings.autoFitHeight && valid) ? (zMin + zMax) * 0.5 : 0.0
        return (mid, scale.isFinite ? scale : 1.0)
    }

    /// 按曲面数量与全局面数预算生成精细/快速两级网格
    static func buildLOD(id: UUID, expr: Expr3D, hex: String,
                         settings: PlotSettings, zMid: Double, scale: Double,
                         activeCount: Int) -> (high: SurfaceMesh, low: SurfaceMesh) {
        let budgetPerSurface = max(200, 4000 / max(1, activeCount))
        let capN = Int(sqrt(Double(budgetPerSurface))) + 1
        let highN = max(18, min(72, min(settings.resolution, capN)))
        // 快速档保证足够细腻，避免拖动时出现锯齿边缘，同时面数约为精细档 1/3
        let lowN = max(18, min(30, Int(Double(highN) * 0.68)))
        let high = buildMesh(id: id, expr: expr, hex: hex, settings: settings,
                             zMid: zMid, scale: scale, n: highN, level: 0)
        let low = buildMesh(id: id, expr: expr, hex: hex, settings: settings,
                            zMid: zMid, scale: scale, n: lowN, level: 1)
        return (high, low)
    }

    /// 构建单个曲面的网格几何（单次表达式求值 + 按法线预计算光照档位）
    static func buildMesh(id: UUID, expr: Expr3D, hex: String,
                          settings: PlotSettings, zMid: Double, scale: Double,
                          n: Int, level: Int) -> SurfaceMesh {
        let n = max(12, min(72, n))
        let x0 = settings.xMin, x1 = settings.xMax
        let y0 = settings.yMin, y1 = settings.yMax
        let dx = (x1 - x0) / Double(n - 1)
        let dy = (y1 - y0) / Double(n - 1)

        var verts = [Vec3]()
        verts.reserveCapacity(n * n)
        for j in 0..<n {
            let y = y0 + Double(j) * dy
            let z = Float(y)
            for i in 0..<n {
                let x = x0 + Double(i) * dx
                let raw = (expr.eval(x, y) - zMid) * scale
                let h: Float = raw.isFinite ? Float(max(-6.0, min(6.0, raw))) : 0
                verts.append(Vec3(x: Float(x), y: h, z: z))
            }
        }

        let light = SIMD3<Float>(0.45, 0.82, 0.35)
        let ambient = settings.ambient
        let bands = shadeBands
        var quads = [SurfaceQuad]()
        quads.reserveCapacity((n - 1) * (n - 1))
        for j in 0..<(n - 1) {
            for i in 0..<(n - 1) {
                let a = j * n + i
                let b = a + 1
                let d = a + n
                let c = d + 1
                let va = verts[a], vb = verts[b], vc = verts[c], vd = verts[d]
                let e1 = SIMD3<Float>(vb.x - va.x, vb.y - va.y, vb.z - va.z)
                let e2 = SIMD3<Float>(vd.x - va.x, vd.y - va.y, vd.z - va.z)
                var nrm = cross(e1, e2)
                let len = length(nrm)
                nrm = len > 1e-6 ? nrm / len : SIMD3<Float>(0, 1, 0)
                // 双面光照：从下方观察时也能看到明暗层次
                let diff = abs(dot(nrm, light))
                let shade = min(1.0, max(0.0, ambient + diff * 0.72))
                let band = min(bands - 1, max(0, Int(shade * Float(bands))))
                let cx = (va.x + vb.x + vc.x + vd.x) * 0.25
                let cy = (va.y + vb.y + vc.y + vd.y) * 0.25
                let cz = (va.z + vb.z + vc.z + vd.z) * 0.25
                quads.append(SurfaceQuad(a: a, b: b, c: c, d: d,
                                         band: band, cx: cx, cy: cy, cz: cz))
            }
        }

        let col = parseHex(hex)
        let bandsFloat = Float(bands - 1)
        let bandRGB: [RGB] = (0..<bands).map { k in
            let f: Float = 0.78 + 0.56 * Float(k) / bandsFloat
            return (min(1, col.0 * f), min(1, col.1 * f), min(1, col.2 * f))
        }
        var sx: Float = 0, sy: Float = 0, sz: Float = 0
        for v in verts { sx += v.x; sy += v.y; sz += v.z }
        let inv = 1.0 / Float(verts.count)
        let center = SIMD3<Float>(sx * inv, sy * inv, sz * inv)
        return SurfaceMesh(id: id, bandRGB: bandRGB, verts: verts,
                           quads: quads, center: center, level: level)
    }

    /// 每帧只做矩阵投影与路径合并：零表达式求值、零几何重建、零 Color 字典哈希
    static func projectScene(meshes: [SurfaceMesh], settings: PlotSettings,
                             camera: Camera3D, size: CGSize) -> ProjectedScene {
        let w = Double(size.width), h = Double(size.height)
        let cx = w * 0.5, cy = h * 0.5
        let focal = Float(h) / (2 * tan(Float(0.82) * 0.5))
        let eye = camera.eye
        let target = camera.target
        let zAxis = normalize(eye - target)
        let xAxis = normalize(cross(SIMD3<Float>(0, 1, 0), zAxis))
        let yAxis = cross(zAxis, xAxis)

        @inline(__always)
        func project(_ p: Vec3) -> CGPoint? {
            let rel = SIMD3<Float>(p.x, p.y, p.z) - eye
            let vx = dot(rel, xAxis)
            let vy = dot(rel, yAxis)
            let vz = dot(rel, zAxis)
            let depth = -vz
            if depth <= 0.15 || !depth.isFinite { return nil }
            let sx = cx + Double(focal * vx / depth)
            let sy = cy - Double(focal * vy / depth)
            if !sx.isFinite || !sy.isFinite { return nil }
            return CGPoint(x: sx, y: sy)
        }
        @inline(__always)
        func projectWorld(_ x: Float, _ y: Float, _ z: Float) -> CGPoint? {
            project(Vec3(x: x, y: y, z: z))
        }

        // 地面网格合并为一条 Path，一次 stroke 提交给 GPU
        var lines: [ProjectedLine] = []
        var axisLen = Float(max(max(abs(settings.xMax), abs(settings.xMin)),
                                max(abs(settings.yMax), abs(settings.yMin)), 6.0))
        if !axisLen.isFinite { axisLen = 6 }
        if settings.showGrid {
            let gc = Color(red: 0.62, green: 0.67, blue: 0.76).opacity(0.45)
            let step: Float = axisLen <= 6.1 ? 1.0 : 2.0
            var grid = Path()
            var v = -axisLen
            var guardCount = 0
            while v <= axisLen + 0.001 && guardCount < 256 {
                if let a = projectWorld(v, 0, -axisLen), let b = projectWorld(v, 0, axisLen) {
                    grid.move(to: a); grid.addLine(to: b)
                }
                if let a = projectWorld(-axisLen, 0, v), let b = projectWorld(axisLen, 0, v) {
                    grid.move(to: a); grid.addLine(to: b)
                }
                v += step
                guardCount += 1
            }
            lines.append(ProjectedLine(path: grid, color: gc, width: 0.7))
        }
        let axes: [(SIMD3<Float>, SIMD3<Float>, Color)] = [
            (SIMD3<Float>(-axisLen, 0, 0), SIMD3<Float>(axisLen, 0, 0), Color(red: 0.88, green: 0.20, blue: 0.24)),
            (SIMD3<Float>(0, -3.2, 0), SIMD3<Float>(0, 3.2, 0), Color(red: 0.16, green: 0.68, blue: 0.30)),
            (SIMD3<Float>(0, 0, -axisLen), SIMD3<Float>(0, 0, axisLen), Color(red: 0.18, green: 0.36, blue: 0.92))
        ]
        for (a, b, c) in axes {
            if let p = projectWorld(a.x, a.y, a.z), let q = projectWorld(b.x, b.y, b.z) {
                var path = Path()
                path.move(to: p); path.addLine(to: q)
                lines.append(ProjectedLine(path: path, color: c, width: 1.5))
            }
        }

        var projected: [(mesh: SurfaceMesh, surface: ProjectedSurface)] = []
        var totalQuads = 0
        projected.reserveCapacity(meshes.count)
        let bands = shadeBands

        for mesh in meshes {
            var pts = [CGPoint?](repeating: nil, count: mesh.verts.count)
            for k in 0..<mesh.verts.count {
                pts[k] = project(mesh.verts[k])
            }
            var bandPaths = [Path](repeating: Path(), count: bands)
            for q in mesh.quads {
                guard let pa = pts[q.a], let pb = pts[q.b],
                      let pc = pts[q.c], let pd = pts[q.d] else { continue }
                // 屏幕空间微量外扩，覆盖相邻面抗锯齿产生的细白缝（条纹）
                let mx = (pa.x + pb.x + pc.x + pd.x) * 0.25
                let my = (pa.y + pb.y + pc.y + pd.y) * 0.25
                @inline(__always)
                func bleed(_ p: CGPoint) -> CGPoint {
                    let dx = p.x - mx, dy = p.y - my
                    let l = hypot(dx, dy)
                    if l < 1e-3 { return p }
                    let k = min(0.6, l * 0.10) / l
                    return CGPoint(x: p.x + dx * k, y: p.y + dy * k)
                }
                bandPaths[q.band].move(to: bleed(pa))
                bandPaths[q.band].addLine(to: bleed(pb))
                bandPaths[q.band].addLine(to: bleed(pc))
                bandPaths[q.band].addLine(to: bleed(pd))
                bandPaths[q.band].closeSubpath()
                totalQuads += 1
            }
            var out: [(color: Color, path: Path)] = []
            for band in 0..<bands {
                if !bandPaths[band].isEmpty {
                    let r = mesh.bandRGB[band]
                    out.append((Color(red: Double(r.0), green: Double(r.1), blue: Double(r.2)),
                                bandPaths[band]))
                }
            }
            if !out.isEmpty {
                let d = length(mesh.center - eye)
                projected.append((mesh, ProjectedSurface(paths: out, depth: d)))
            }
        }
        // 曲面按与相机距离远→近绘制（简化 painter's algorithm）
        projected.sort { $0.surface.depth > $1.surface.depth }
        return ProjectedScene(lines: lines,
                              surfaces: projected.map { $0.surface },
                              quadCount: totalQuads)
    }

    private static func parseHex(_ hex: String) -> RGB {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return (0.2, 0.5, 0.95) }
        return (Float((v >> 16) & 255) / 255,
                Float((v >> 8) & 255) / 255,
                Float(v & 255) / 255)
    }
}
