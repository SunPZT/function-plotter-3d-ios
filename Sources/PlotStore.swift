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
    @Published var rendererError: String?
    @Published var diagInfo = ""

    static let palette = ["#1f77b4", "#d62728", "#2ca02c", "#9467bd",
                          "#ff7f0e", "#17becf", "#8c564b", "#e377c2"]
    private weak var renderer: MetalRenderer?
    private let saveKey = "function_plotter_3d_v1"
    private var rebuildPending = false

    init() {
        restore()
        if surfaces.isEmpty {
            _ = add("z=sin(x)cos(y)")
            _ = add("z=(x^2+y^2)/8-2")
        }
    }

    func bind(renderer: MetalRenderer) {
        self.renderer = renderer
        renderer.surfaces = surfaces
        renderer.settings = settings
        renderer.rebuildGeometry()
        diagInfo = renderer.diagInfo
    }

    /// 合并连续变更，每轮 runloop 最多重建一次几何，避免快速增删/调滑块时堆积重建
    private func sync() {
        guard let r = renderer else { return }
        r.surfaces = surfaces
        r.settings = settings
        guard !rebuildPending else { return }
        rebuildPending = true
        DispatchQueue.main.async { [weak self, weak r] in
            self?.rebuildPending = false
            r?.rebuildGeometry()
            self?.diagInfo = r?.diagInfo ?? ""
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
        // 防止删除动画延时闭包重复触发重建（删空最后两条函数时尤其容易叠加）
        guard surfaces.contains(where: { $0.id == id }) else { return }
        surfaces.removeAll { $0.id == id }
        sync(); save()
    }

    func updateSettings(_ body: (inout PlotSettings) -> Void) {
        body(&settings)
        sync(); save()
    }

    func exportPNG() {
        guard let r = renderer else { return }
        r.snapshotHandler = { [weak self] img in
            self?.shareImage = img
        }
        r.requestDraw()
    }

    func resetCamera() {
        guard let r = renderer else { return }
        r.yaw = 0.72; r.pitch = 0.48; r.distance = 17; r.panX = 0; r.panZ = 0
        r.requestDraw()
    }

    // MARK: - 持久化

    private func save() {
        var d: [String: Any] = [
            "surfaces": surfaces.map { ["expr": $0.expr, "color": $0.colorHex, "visible": $0.visible] },
            "res": settings.resolution,
            "x0": settings.xMin, "x1": settings.xMax,
            "y0": settings.yMin, "y1": settings.yMax,
            "autoFit": settings.autoFitHeight,
            "grid": settings.showGrid,
            "ambient": settings.ambient
        ]
        // 重建需要表达式文本（SurfaceInput.compiled 不持久化）
        d["raw"] = surfaces.map { $0.expr }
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
