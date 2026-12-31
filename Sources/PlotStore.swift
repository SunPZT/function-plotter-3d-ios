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
    @Published private(set) var meshing = false

    static let palette = ["#1f77b4", "#d62728", "#2ca02c", "#9467bd",
                          "#ff7f0e", "#17becf", "#8c564b", "#e377c2"]
    private let saveKey = "function_plotter_3d_v1"
    private var highMeshes: [SurfaceMesh] = []
    private var lowMeshes: [SurfaceMesh] = []
    private var rebuildPending = false
    private var generation = 0

    init() {
        restore()
        // 旧版本保存的高精度配置自动降到流畅档，避免加载卡顿
        if settings.resolution > 72 { settings.resolution = 48 }
        if surfaces.isEmpty {
            _ = add("z=sin(x)cos(y)")
            _ = add("z=(x^2+y^2)/8-2")
        }
        rebuildGeometry()
    }

    /// 每帧投影：fast 时直接使用预先缓存好的低精度网格，零表达式求值
    func project(camera: Camera3D, size: CGSize, fast: Bool) -> ProjectedScene {
        SurfaceGeometry.projectScene(meshes: fast ? lowMeshes : highMeshes,
                                     settings: settings, camera: camera, size: size)
    }

    func exportPNG(camera: Camera3D) {
        shareImage = renderPlotPNG(store: self, camera: camera)
    }

    /// 合并连续变更，每轮 runloop 最多调度一次几何重建
    private func sync() {
        guard !rebuildPending else { return }
        rebuildPending = true
        DispatchQueue.main.async { [weak self] in
            self?.rebuildPending = false
            self?.rebuildGeometry()
        }
    }

    /// 粗扫描 z 范围在主线程完成（很快），网格生成移动到后台线程，不阻塞界面和手势
    private func rebuildGeometry() {
        generation += 1
        let gen = generation
        let active = surfaces.filter { $0.visible }
        guard !active.isEmpty else {
            highMeshes = []
            lowMeshes = []
            meshing = false
            diagInfo = "暂无曲面"
            return
        }
        let s = settings
        guard (s.xMax - s.xMin) > 1e-6, (s.yMax - s.yMin) > 1e-6 else {
            highMeshes = []
            lowMeshes = []
            meshing = false
            diagInfo = "暂无曲面"
            return
        }

        let range = SurfaceGeometry.scanHeightRange(exprs: active.map { $0.compiled }, settings: s)
        let snap = active.map { ($0.id, $0.compiled, $0.colorHex) }
        meshing = true
        diagInfo = "正在生成曲面…"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var hi: [SurfaceMesh] = []
            var lo: [SurfaceMesh] = []
            hi.reserveCapacity(snap.count)
            lo.reserveCapacity(snap.count)
            for item in snap {
                let pair = SurfaceGeometry.buildLOD(id: item.0, expr: item.1, hex: item.2,
                                                    settings: s, zMid: range.mid,
                                                    scale: range.scale,
                                                    activeCount: snap.count)
                hi.append(pair.high)
                lo.append(pair.low)
            }
            DispatchQueue.main.async {
                guard let self = self, self.generation == gen else { return }
                self.highMeshes = hi
                self.lowMeshes = lo
                self.meshing = false
                let quads = hi.reduce(0) { $0 + $1.quads.count }
                self.diagInfo = "\(hi.count) 个曲面 · \(quads * 2) 个三角面 · 拖动自动降精度"
            }
        }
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
