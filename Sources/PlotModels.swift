import Foundation

struct SurfaceInput: Identifiable {
    let id: UUID
    let expr: String
    let colorHex: String
    var visible: Bool
    let compiled: Expr3D
}

struct PlotSettings {
    // 默认偏低精度：保证首次加载和拖动缩放都跟手，可在设置里手动调高
    var resolution: Int = 48
    var xMin: Double = -5
    var xMax: Double = 5
    var yMin: Double = -5
    var yMax: Double = 5
    var autoFitHeight: Bool = true
    var showGrid: Bool = true
    var ambient: Float = 0.34
}

typealias RGB = (Float, Float, Float)
