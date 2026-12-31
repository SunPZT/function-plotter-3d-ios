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

fileprivate struct Vec3 {
    var x: Float, y: Float, z: Float
}

private struct Triangle {
    var a: Int, b: Int, c: Int
    var band: Int          // 0..3 光照档位
    var cx: Float, cy: Float, cz: Float   // 面中心（用于深度排序）
}

struct SurfaceMesh {
    let id: UUID
    let baseRGB: (Float, Float, Float)
    let bandColors: [Color]
    let verts: [Vec3]
    let triangles: [Triangle]
    let center: SIMD3<Float>
}

// MARK: - 投影结果

struct ProjectedLine {
    let from: CGPoint
    let to: CGPoint
    let color: Color
    let width: CGFloat
}

struct ProjectedSurface {
    let paths: [Color: Path]
    let depth: Float       // 曲面中心到相机距离（远→近绘制）
}

struct ProjectedScene {
    let lines: [ProjectedLine]
    let surfaces: [ProjectedSurface]
    let triangleCount: Int
}

// MARK: - 几何与投影引擎

enum SurfaceGeometry {

    /// 构建单个曲面的网格几何（含按法线预计算的光照档位）
    static func buildMesh(id: UUID, expr: Expr3D, hex: String,
                          settings: PlotSettings,
                          zMid: Double, scale: Double) -> SurfaceMesh {
        let n = max(24, min(120, settings.resolution))
        let x0 = settings.xMin, x1 = settings.xMax
        let y0 = settings.yMin, y1 = settings.yMax
        let dx = (x1 - x0) / Double(n - 1)
        let dy = (y1 - y0) / Double(n - 1)

        let toY: (Double) -> Float = { v in
            let t = (v - zMid) * scale
            if !t.isFinite { return 0 }
            return Float(max(-6.0, min(6.0, t)))
        }

        var heights = [Float](repeating: 0, count: n * n)
        for j in 0..<n {
            let y = y0 + Double(j) * dy
            for i in 0..<n {
                let x = x0 + Double(i) * dx
                heights[j * n + i] = toY(expr.eval(x, y))
            }
        }

        var verts = [Vec3]()
        verts.reserveCapacity(n * n)
        for j in 0..<n {
            let z = Float(y0 + Double(j) * dy)
            for i in 0..<n {
                let x = Float(x0 + Double(i) * dx)
                verts.append(Vec3(x: x, y: heights[j * n + i], z: z))
            }
        }

        let light = SIMD3<Float>(0.45, 0.82, 0.35)
        let ambient = settings.ambient
        var triangles = [Triangle]()
        triangles.reserveCapacity((n - 1) * (n - 1) * 2)
        for j in 0..<(n - 1) {
            for i in 0..<(n - 1) {
                let a = j * n + i
                let b = a + 1
                let c = a + n
                let d = c + 1
                let pairs = [(a, c, b), (b, c, d)]
                for (p, q, r) in pairs {
                    let va = verts[p], vb = verts[q], vc = verts[r]
                    let e1 = SIMD3<Float>(vb.x - va.x, vb.y - va.y, vb.z - va.z)
                    let e2 = SIMD3<Float>(vc.x - va.x, vc.y - va.y, vc.z - va.z)
                    var nrm = cross(e2, e1)
                    let len = length(nrm)
                    nrm = len > 1e-6 ? nrm / len : SIMD3<Float>(0, 1, 0)
                    let diff = max(dot(nrm, light), 0)
                    let shade = min(1.0, max(0.0, ambient + diff * 0.78))
                    let band = min(3, max(0, Int(shade * 4)))
                    let cx = (va.x + vb.x + vc.x) / 3
                    let cy = (va.y + vb.y + vc.y) / 3
                    let cz = (va.z + vb.z + vc.z) / 3
                    triangles.append(Triangle(a: p, b: q, c: r, band: band,
                                              cx: cx, cy: cy, cz: cz))
                }
            }
        }

        let col = parseHex(hex)
        let factors: [Float] = [0.78, 0.98, 1.18, 1.38]
        let bandColors = factors.map { f in
            Color(red: Double(min(1, col.0 * f)),
                  green: Double(min(1, col.1 * f)),
                  blue: Double(min(1, col.2 * f)))
        }
        let cx = verts.reduce(Float(0)) { $0 + $1.x } / Float(verts.count)
        let cy = verts.reduce(Float(0)) { $0 + $1.y } / Float(verts.count)
        let cz = verts.reduce(Float(0)) { $0 + $1.z } / Float(verts.count)
        return SurfaceMesh(id: id, baseRGB: col, bandColors: bandColors,
                           verts: verts, triangles: triangles,
                           center: SIMD3<Float>(cx, cy, cz))
    }

    /// 每帧只做投影与路径合并，不重算表达式、不重建几何
    static func projectScene(meshes: [SurfaceMesh], settings: PlotSettings,
                             camera: Camera3D, size: CGSize,
                             fast: Bool) -> ProjectedScene {
        let w = Double(size.width), h = Double(size.height)
        let cx = w * 0.5, cy = h * 0.5
        let focal = Float(h) / (2 * tan(Float(0.82) * 0.5))
        let eye = camera.eye
        let target = camera.target
        let zAxis = normalize(eye - target)
        let xAxis = normalize(cross(SIMD3<Float>(0, 1, 0), zAxis))
        let yAxis = cross(zAxis, xAxis)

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
        func projectWorld(_ x: Float, _ y: Float, _ z: Float) -> CGPoint? {
            project(Vec3(x: x, y: y, z: z))
        }

        // 地面网格与坐标轴
        var lines: [ProjectedLine] = []
        var axisLen = Float(max(max(abs(settings.xMax), abs(settings.xMin)),
                                max(abs(settings.yMax), abs(settings.yMin)), 6.0))
        if !axisLen.isFinite { axisLen = 6 }
        if settings.showGrid {
            let gc = Color(red: 0.62, green: 0.67, blue: 0.76).opacity(0.45)
            let step: Float = axisLen <= 6.1 ? 1.0 : 2.0
            var v = -axisLen
            var guardCount = 0
            while v <= axisLen + 0.001 && guardCount < 256 {
                if let a = projectWorld(v, 0, -axisLen), let b = projectWorld(v, 0, axisLen) {
                    lines.append(ProjectedLine(from: a, to: b, color: gc, width: 0.7))
                }
                if let a = projectWorld(-axisLen, 0, v), let b = projectWorld(axisLen, 0, v) {
                    lines.append(ProjectedLine(from: a, to: b, color: gc, width: 0.7))
                }
                v += step
                guardCount += 1
            }
        }
        let axes: [(SIMD3<Float>, SIMD3<Float>, Color)] = [
            (SIMD3<Float>(-axisLen, 0, 0), SIMD3<Float>(axisLen, 0, 0), Color(red: 0.88, green: 0.20, blue: 0.24)),
            (SIMD3<Float>(0, -3.2, 0), SIMD3<Float>(0, 3.2, 0), Color(red: 0.16, green: 0.68, blue: 0.30)),
            (SIMD3<Float>(0, 0, -axisLen), SIMD3<Float>(0, 0, axisLen), Color(red: 0.18, green: 0.36, blue: 0.92))
        ]
        for (a, b, c) in axes {
            if let p = projectWorld(a.x, a.y, a.z), let q = projectWorld(b.x, b.y, b.z) {
                lines.append(ProjectedLine(from: p, to: q, color: c, width: 1.5))
            }
        }

        var projected: [(mesh: SurfaceMesh, surface: ProjectedSurface)] = []
        var totalTriangles = 0
        let stride = fast ? 2 : 1

        for mesh in meshes {
            let pts = mesh.verts.map { project($0) }
            var paths: [Color: Path] = [:]
            for band in 0..<4 { paths[mesh.bandColors[band]] = Path() }
            var count = 0
            for (idx, t) in mesh.triangles.enumerated() {
                // 拖动中抽稀：按三角形序号跳采，几何仍保持原缓存
                if stride > 1 && (idx % (stride * stride) != 0) { continue }
                guard let pa = pts[t.a], let pb = pts[t.b], let pc = pts[t.c] else { continue }
                let color = mesh.bandColors[t.band]
                var path = paths[color] ?? Path()
                path.move(to: pa)
                path.addLine(to: pb)
                path.addLine(to: pc)
                path.closeSubpath()
                paths[color] = path
                count += 1
            }
            totalTriangles += count
            let d = length(mesh.center - eye)
            let nonempty = paths.filter { !$0.value.isEmpty }
            if !nonempty.isEmpty {
                projected.append((mesh, ProjectedSurface(paths: nonempty, depth: d)))
            }
        }
        // 曲面按与相机距离远→近绘制（简化 painter's algorithm）
        projected.sort { $0.surface.depth > $1.surface.depth }
        return ProjectedScene(lines: lines,
                              surfaces: projected.map { $0.surface },
                              triangleCount: totalTriangles)
    }

    private static func parseHex(_ hex: String) -> (Float, Float, Float) {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return (0.2, 0.5, 0.95) }
        return (Float((v >> 16) & 255) / 255,
                Float((v >> 8) & 255) / 255,
                Float(v & 255) / 255)
    }
}
