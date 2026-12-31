import Foundation

struct SurfaceInput: Identifiable {
    let id: UUID
    let expr: String
    let colorHex: String
    var visible: Bool
    let compiled: Expr3D
}

struct PlotSettings {
    var resolution: Int = 96
    var xMin: Double = -5
    var xMax: Double = 5
    var yMin: Double = -5
    var yMax: Double = 5
    var autoFitHeight: Bool = true
    var showGrid: Bool = true
    var ambient: Float = 0.34
}
