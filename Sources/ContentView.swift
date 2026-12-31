import SwiftUI

struct ContentView: View {
    @StateObject private var store = PlotStore()
    @State private var input = ""
    @State private var camera = Camera3D.default

    var body: some View {
        ZStack {
            backgroundGlow

            VStack(spacing: 10) {
                header
                inputBar
                if store.surfaces.isEmpty {
                    Text("在上方输入表达式并点「添加」开始绘图")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(height: 50)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(store.surfaces) { s in
                                SurfaceRow(store: store, item: s)
                                    .frame(width: 250)
                                    .transition(.opacity.combined(with: .move(edge: .trailing)))
                            }
                        }
                        .padding(.horizontal, 14)
                    }
                    .frame(height: 50)
                }

                ZStack(alignment: .topTrailing) {
                    PlotCanvas(store: store, camera: $camera)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.65), lineWidth: 1)
                        )
                        .shadow(color: Color.black.opacity(0.08), radius: 14, y: 5)

                    legend
                        .padding(12)
                        .allowsHitTesting(false)
                }
                .padding(.horizontal, 14)

                VStack(spacing: 4) {
                    if !store.diagInfo.isEmpty {
                        Text(store.diagInfo)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    hintBar
                }
            }
            .padding(.vertical, 10)
        }
        .alert("表达式有误", isPresented: $store.showError) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(store.errorMessage ?? "")
        }
        .sheet(isPresented: Binding(
            get: { store.shareImage != nil },
            set: { if !$0 { store.shareImage = nil } }
        )) {
            if let img = store.shareImage {
                ShareSheet(items: [img])
            }
        }
        .sheet(isPresented: $store.showSettings) {
            SettingsSheet().environmentObject(store)
        }
    }

    // MARK: - 背景（系统高斯模糊）

    private var backgroundGlow: some View {
        // 用系统 GPU 渐变替代全屏大半径高斯模糊，减少每帧填充开销；
        // 卡片仍保留 .ultraThinMaterial / .regularMaterial 系统高斯模糊
        ZStack {
            LinearGradient(colors: [
                Color(red: 0.88, green: 0.93, blue: 1.0),
                Color(red: 0.94, green: 0.90, blue: 0.99),
                Color(red: 0.88, green: 0.97, blue: 0.96)
            ], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [
                Color(red: 0.45, green: 0.58, blue: 1.0).opacity(0.40),
                Color.clear
            ], center: .topLeading, startRadius: 10, endRadius: 340)
            RadialGradient(colors: [
                Color(red: 0.95, green: 0.48, blue: 0.68).opacity(0.32),
                Color.clear
            ], center: .topTrailing, startRadius: 10, endRadius: 320)
            RadialGradient(colors: [
                Color(red: 0.32, green: 0.85, blue: 0.78).opacity(0.30),
                Color.clear
            ], center: .bottomLeading, startRadius: 10, endRadius: 340)
        }
        .ignoresSafeArea()
    }

    // MARK: - 顶栏

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "cube.transparent")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.blue)
            Text("三维函数绘图器")
                .font(.system(size: 17, weight: .semibold))
            Spacer()
            toolButton("arrow.counterclockwise", title: "复位视角") {
                withAnimation(.easeOut(duration: 0.25)) { camera = .default }
            }
            toolButton("square.and.arrow.up", title: "导出图片") {
                store.exportPNG(camera: camera)
            }
            toolButton("gearshape", title: "设置") { store.showSettings = true }
        }
        .padding(.horizontal, 16)
    }

    private func toolButton(_ icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 34, height: 34)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.6), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    // MARK: - 输入栏

    private var inputBar: some View {
        HStack(spacing: 8) {
            Text("z =")
                .font(.system(size: 14, weight: .medium, design: .serif))
                .foregroundStyle(.secondary)
                .padding(.leading, 6)
            TextField("sin(x)cos(y) 或 (x^2+y^2)/8-2", text: $input)
                .font(.system(size: 15, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .keyboardType(.asciiCapable)
                .submitLabel(.done)
                .onSubmit { submit() }
            Button(action: submit) {
                Text("添加")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(LinearGradient(colors: [Color(red: 0.36, green: 0.56, blue: 1.0),
                                                        Color(red: 0.24, green: 0.42, blue: 0.96)],
                                               startPoint: .top, endPoint: .bottom),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .padding(.trailing, 3)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Color.white.opacity(0.65), lineWidth: 0.9))
        .padding(.horizontal, 14)
    }

    private func submit() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if store.add(text) { input = "" }
    }

    // MARK: - 图例

    private var legend: some View {
        VStack(alignment: .trailing, spacing: 3) {
            ForEach(store.surfaces.filter { $0.visible }) { s in
                HStack(spacing: 5) {
                    Circle().fill(Color(hex: s.colorHex)).frame(width: 7, height: 7)
                    Text("z = \(s.expr)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
            }
        }
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - 底部提示

    private var hintBar: some View {
        HStack(spacing: 12) {
            Label("单指旋转", systemImage: "hand.point.up")
            Label("双指缩放/平移", systemImage: "hand.raised")
            Label("双击复位", systemImage: "arrow.counterclockwise")
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial, in: Capsule())
    }
}
