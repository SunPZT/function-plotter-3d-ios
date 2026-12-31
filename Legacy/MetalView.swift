import SwiftUI
import UIKit
import MetalKit

/// Metal 画布包装：手势直接改渲染器相机标量，绕开 SwiftUI 状态更新，
/// 因此拖动/缩放全程零界面重组、零几何重算，稳定 60fps。
struct MetalView: UIViewRepresentable {
    @ObservedObject var store: PlotStore

    func makeCoordinator() -> Coordinator { Coordinator(store: store) }

    func makeUIView(context: Context) -> MTKView {
        let v = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        v.isUserInteractionEnabled = true
        v.backgroundColor = UIColor(red: 0.97, green: 0.98, blue: 1.0, alpha: 1)
        context.coordinator.attach(to: v)
        return v
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        // 不在这里同步相机状态：避免拖动时触发 SwiftUI 更新导致掉帧
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private let store: PlotStore
        private var renderer: MetalRenderer?
        private var lastPinchScale: CGFloat = 1
        private var lastPan2 = CGPoint.zero

        init(store: PlotStore) {
            self.store = store
            super.init()
        }

        func attach(to v: MTKView) {
            do {
                let r = try MetalRenderer(view: v)
                self.renderer = r
                store.bind(renderer: r)
                installGestures(on: v)
            } catch {
                store.rendererError = "图形初始化失败：\(error.localizedDescription)"
            }
        }

        private func installGestures(on v: MTKView) {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(onPan(_:)))
            pan.minimumNumberOfTouches = 1
            pan.maximumNumberOfTouches = 1
            pan.delegate = self

            let pan2 = UIPanGestureRecognizer(target: self, action: #selector(onPan2(_:)))
            pan2.minimumNumberOfTouches = 2
            pan2.maximumNumberOfTouches = 2
            pan2.delegate = self

            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(onPinch(_:)))
            pinch.delegate = self

            let tap = UITapGestureRecognizer(target: self, action: #selector(onReset(_:)))
            tap.numberOfTapsRequired = 2

            v.addGestureRecognizer(pan)
            v.addGestureRecognizer(pan2)
            v.addGestureRecognizer(pinch)
            v.addGestureRecognizer(tap)
        }

        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            if let pan = g as? UIPanGestureRecognizer, pan.minimumNumberOfTouches == 1 {
                return pan.numberOfTouches == 1
            }
            return true
        }

        @objc private func onPan(_ g: UIPanGestureRecognizer) {
            guard let r = renderer else { return }
            let d = g.translation(in: g.view)
            g.setTranslation(.zero, in: g.view)
            r.yaw -= Float(d.x) * 0.0085
            r.pitch = max(-1.35, min(1.35, r.pitch + Float(d.y) * 0.0085))
            r.requestDraw()
        }

        @objc private func onPan2(_ g: UIPanGestureRecognizer) {
            guard let r = renderer else { return }
            let p = g.location(in: g.view)
            if g.state == .began { lastPan2 = p; return }
            let d = CGPoint(x: p.x - lastPan2.x, y: p.y - lastPan2.y)
            lastPan2 = p
            let s = r.distance * 0.0022
            r.panX -= Float(d.x) * s
            r.panZ -= Float(d.y) * s
            r.requestDraw()
        }

        @objc private func onPinch(_ g: UIPinchGestureRecognizer) {
            guard let r = renderer else { return }
            if g.state == .began { lastPinchScale = 1; return }
            let factor = g.scale / max(lastPinchScale, 0.01)
            lastPinchScale = g.scale
            r.distance = max(4.0, min(70.0, r.distance / Float(factor)))
            r.requestDraw()
        }

        @objc private func onReset(_ g: UITapGestureRecognizer) {
            guard let r = renderer else { return }
            r.yaw = 0.72; r.pitch = 0.48; r.distance = 17; r.panX = 0; r.panZ = 0
            r.requestDraw()
        }
    }
}
