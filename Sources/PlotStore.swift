import Foundation
import SwiftUI
import UIKit

final class PlotStore: ObservableObject {
    @Published var surfaces: [SurfaceInput] = []
    @Published var settings = PlotSettings()
    @Published var errorMessage: String?
    @Published var showError = false
    @Published var showSettings = false
    @Published var shareImage: UIImage?
    @Published var diagInfo = ""

    static let palette = ["#1f77b4", "#d62728", "#2ca02c", "#9467bd",
                          "#ff7f0e", "#17becf", "#8c564b", "#e377c2"]
    private let saveKey = "function_plotter_3d_v1"
    private var meshes: [SurfaceMesh] = []
    private var rebuildPending = false

    init() {
        restore()
        if surfaces.isEmpty {
            _ = add("z=sin(x)cos(y)")
            _ = add("z=(x^2+y^2)/8-2")
        }
        rebuildGeometry()
    }

    /// 每帧投影：只读缓存几何，不重新求值表达式
    func project(camera: Camera3D, size: CGSize, fast: Bool) -> ProjectedScene {
        SurfaceGeometry.projectScene(meshes: meshes, settings: settings,
                                     camera: camera, size: size, fast: fast)
    }

    func exportPNG(camera: Camera3D) {
        shareImage = renderPlotPNG(store: self, camera: camera)
    }

    /// 合并连续变更，每轮 runloop 最多重建一次几何
    private func sync() {
        guard !rebuildPending else { return }
        rebuildPending = true
        DispatchQueue.main.async { [weak self] in
            self?.rebuildPending = false
            self?.rebuildGeometry()
        }
    }

    private func rebuildGeometry() {
        let active = surfaces.filter { $0.visible }
        guard !active.isEmpty else {
            meshes = []
            diagInfo = "暂无曲面"
            return
        }
        let s = settings
        let x0 = s.xMin.isFinite ? s.xMin : -5
        let x1 = s.xMax.isFinite ? s.xMax : 5
        let y0 = s.yMin.isFinite ? s.yMin : -5
        let y1 = s.yMax.isFinite ? s.yMax : 5
        let n = max(24, min(120, s.resolution))
        let dx = (x1 - x0) / Double(n - 1)
        let dy = (y1 - y0) / Double(n - 1)
        guard dx > 1e-6, dy > 1e-6 else {
            meshes = []
            diagInfo = "暂无曲面"
            return
        }

        var zMin = Double.infinity, zMax = -Double.infinity
        for item in active {
            for j in 0..<n {
                let y = y0 + Double(j) * dy
                for i in 0..<n {
                    let z = item.compiled.eval(x0 + Double(i) * dx, y)
                    if z.isFinite {
                        if z < zMin { zMin = z }
                        if z > zMax { zMax = z }
                    }
                }
            }
        }
        let valid = zMin.isFinite && zMax.isFinite && zMax >= zMin
        let zSpan = valid ? max(zMax - zMin, 1e-6) : 2.0
        let scale = (s.autoFitHeight ? 2.8 : 1.0) / (s.autoFitHeight ? zSpan : 3.0)
        let zMid = (s.autoFitHeight && valid) ? (zMin + zMax) * 0.5 : 0.0

        var built: [SurfaceMesh] = []
        for item in active {
            built.append(SurfaceGeometry.buildMesh(
                id: item.id, expr: item.compiled, hex: item.colorHex,
                settings: s, zMid: zMid, scale: scale))
        }
        meshes = built
        let tris = built.reduce(0) { $0 + $1.triangles.count }
        diagInfo = "\(built.count) 个曲面 · \(tris) 个三角面"
    }

    @discardableResult
    func add(_ text: String) -> Bool {
        do {
            let expr = try Expr3D.parse(text)
            let clean = Expr3D.stripPrefix(text)
            let hex = Self.palette[surfaces.count % Self.palette.count]
            surfaces.append(SurfaceInput(id: UUID(), expr: clean,
                                         colorHex: hex, visible: true, compiled: expr))
            sync(); save()
            return true
        } catch {
            errorMessage = error.localizedDescription
            showError = true
            return false
        }
    }

    func toggleVisible(_ id: UUID) {
        guard let i = surfaces.firstIndex(where: { $0.id == id }) else { return }
        surfaces[i].visible.toggle()
        sync(); save()
    }

    func remove(_ id: UUID) {
        guard surfaces.contains(where: { $0.id == id }) else { return }
        surfaces.removeAll { $0.id == id }
        sync(); save()
    }

    func updateSettings(_ body: (inout PlotSettings) -> Void) {
        body(&settings)
        sync(); save()
    }

    // MARK: - 持久化

    private func save() {
        let d: [String: Any] = [
            "surfaces": surfaces.map { ["expr": $0.expr, "color": $0.colorHex, "visible": $0.visible] },
            "res": settings.resolution,
            "x0": settings.xMin, "x1": settings.xMax,
            "y0": settings.yMin, "y1": settings.yMax,
            "autoFit": settings.autoFitHeight,
            "grid": settings.showGrid,
            "ambient": settings.ambient
        ]
        UserDefaults.standard.set(d, forKey: saveKey)
    }

    private func restore() {
        guard let d = UserDefaults.standard.dictionary(forKey: saveKey) else { return }
        if let res = d["res"] as? Int { settings.resolution = res }
        if let x0 = d["x0"] as? Double { settings.xMin = x0 }
        if let x1 = d["x1"] as? Double { settings.xMax = x1 }
        if let y0 = d["y0"] as? Double { settings.yMin = y0 }
        if let y1 = d["y1"] as? Double { settings.yMax = y1 }
        if let a = d["autoFit"] as? Bool { settings.autoFitHeight = a }
        if let g = d["grid"] as? Bool { settings.showGrid = g }
        if let am = d["ambient"] as? Float { settings.ambient = am }
        if let arr = d["surfaces"] as? [[String: Any]] {
            for item in arr {
                guard let expr = item["expr"] as? String,
                      let compiled = try? Expr3D.parse(expr) else { continue }
                surfaces.append(SurfaceInput(
                    id: UUID(), expr: expr,
                    colorHex: item["color"] as? String ?? "#1f77b4",
                    visible: item["visible"] as? Bool ?? true,
                    compiled: compiled))
            }
        }
    }
}
