import SwiftUI
import UIKit

/// SwiftUI Canvas 3D 投影画布：几何在后台一次性缓存为高/低两级 LOD，
/// 拖动与缩放只做矩阵投影并合并为少量 Path 提交给 GPU 合成，
/// 不依赖 Metal，彻底规避 A11 / iOS 16 驱动兼容问题。
struct PlotCanvas: View {
    @ObservedObject var store: PlotStore
    @Binding var camera: Camera3D
    @State private var dragging = false
    @State private var pinching = false
    @State private var lastScale: CGFloat = 1
    @State private var lastTrans = CGSize.zero

    var body: some View {
        Canvas { ctx, size in
            let scene = store.project(camera: camera, size: size, fast: dragging)
            ctx.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .color(Color(red: 0.97, green: 0.98, blue: 1.0)))
            for line in scene.lines {
                ctx.stroke(line.path, with: .color(line.color), lineWidth: line.width)
            }
            for surface in scene.surfaces {
                for (color, path) in surface.paths {
                    ctx.fill(path, with: .color(color))
                }
            }
        }
        .background(Color(red: 0.97, green: 0.98, blue: 1.0))
        .simultaneousGesture(dragGesture)
        .simultaneousGesture(pinchGesture)
        .onTapGesture(count: 2) {
            withAnimation(.easeOut(duration: 0.25)) { camera = .default }
        }
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { v in
                dragging = true
                let dx = Float(v.translation.width - lastTrans.width)
                let dy = Float(v.translation.height - lastTrans.height)
                lastTrans = v.translation
                if pinching {
                    let s = camera.distance * 0.0025
                    camera.panX -= dx * s
                    camera.panZ -= dy * s
                } else {
                    camera.yaw -= dx * 0.0085
                    camera.pitch = max(-1.35, min(1.35, camera.pitch + dy * 0.0085))
                }
            }
            .onEnded { _ in
                dragging = false
                pinching = false
                lastTrans = .zero
                lastScale = 1
            }
    }

    private var pinchGesture: some Gesture {
        MagnificationGesture()
            .onChanged { s in
                dragging = true
                pinching = true
                let factor = s / max(lastScale, 0.01)
                lastScale = s
                camera.distance = max(4.0, min(70.0, camera.distance / Float(factor)))
            }
            .onEnded { _ in
                dragging = false
                pinching = false
                lastScale = 1
            }
    }
}

/// 导出 PNG：用与画布完全相同的投影结果，直接绘制到离屏 CGContext
func renderPlotPNG(store: PlotStore, camera: Camera3D) -> UIImage? {
    let size = CGSize(width: 1080, height: 1080)
    let scene = store.project(camera: camera, size: size, fast: false)
    let fmt = UIGraphicsImageRendererFormat.default()
    fmt.opaque = true
    fmt.scale = 1
    return UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
        UIColor(red: 0.97, green: 0.98, blue: 1.0, alpha: 1).setFill()
        ctx.fill(CGRect(origin: .zero, size: size))
        for line in scene.lines {
            UIColor(line.color).setStroke()
            ctx.cgContext.setLineWidth(line.width * 2)
            ctx.cgContext.addPath(line.path.cgPath)
            ctx.cgContext.strokePath()
        }
        for surface in scene.surfaces {
            for (color, path) in surface.paths {
                UIColor(color).setFill()
                path.fill()
            }
        }
    }
}
