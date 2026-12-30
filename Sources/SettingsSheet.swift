import SwiftUI

struct SettingsSheet: View {
    @EnvironmentObject private var store: PlotStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(colors: [
                    Color(red: 0.90, green: 0.94, blue: 1.0),
                    Color(red: 0.95, green: 0.91, blue: 0.99)
                ], startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 16) {
                        card {
                            Text("画质与性能").font(.headline)
                            stepperRow("网格精度",
                                       value: store.settings.resolution,
                                       range: 32...120, step: 16,
                                       format: { "\($0) × \($0)" }) { v in
                                store.updateSettings { $0.resolution = v }
                            }
                            Text("精度越高曲面越细腻；旋转拖动时不会重新计算网格，因此不影响跟手度。")
                                .font(.caption).foregroundStyle(.secondary)
                            toggleRow("自动适配高度", isOn: store.settings.autoFitHeight) { v in
                                store.updateSettings { $0.autoFitHeight = v }
                            }
                            toggleRow("显示地面网格", isOn: store.settings.showGrid) { v in
                                store.updateSettings { $0.showGrid = v }
                            }
                            sliderRow("环境亮度", value: Binding(
                                get: { store.settings.ambient },
                                set: { v in store.updateSettings { $0.ambient = v } }
                            ), range: 0.15...0.65)
                        }

                        card {
                            Text("定义域范围").font(.headline)
                            rangeRow("X 最小", value: store.settings.xMin, range: -20...19) { v in
                                store.updateSettings { $0.xMin = min(v, $0.xMax - 0.5) }
                            }
                            rangeRow("X 最大", value: store.settings.xMax, range: -19...20) { v in
                                store.updateSettings { $0.xMax = max(v, $0.xMin + 0.5) }
                            }
                            rangeRow("Y 最小", value: store.settings.yMin, range: -20...19) { v in
                                store.updateSettings { $0.yMin = min(v, $0.yMax - 0.5) }
                            }
                            rangeRow("Y 最大", value: store.settings.yMax, range: -19...20) { v in
                                store.updateSettings { $0.yMax = max(v, $0.yMin + 0.5) }
                            }
                            Button("恢复默认范围") {
                                store.updateSettings { s in
                                    s.xMin = -5; s.xMax = 5; s.yMin = -5; s.yMax = 5
                                }
                            }
                            .font(.subheadline).foregroundStyle(.blue)
                        }

                        card {
                            Text("使用说明").font(.headline)
                            Text("""
                            · 在顶部输入 z = 后面的表达式，点「添加」即可绘制，例如 sin(x)cos(y)、(x^2+y^2)/8-2
                            · 支持 sin、cos、tan、cot、sec、csc、ln、log、sqrt、abs、exp 等函数，可省略乘号（2x、xy、2(x+y)）
                            · 单指拖动旋转视角，双指捏合缩放、双指拖动平移，双击复位
                            · 左右滑动函数卡片或点 ✕ 删除；点眼睛图标可临时隐藏某条曲面
                            · 点右上角箭头可把当前画面导出为 PNG 图片
                            · 所有函数和设置会自动保存在手机上
                            """)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineSpacing(5)
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) { content() }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.7), lineWidth: 1))
    }

    private func toggleRow(_ title: String, isOn: Bool, change: @escaping (Bool) -> Void) -> some View {
        HStack {
            Text(title).font(.subheadline)
            Spacer()
            Toggle("", isOn: Binding(get: { isOn }, set: change))
                .labelsHidden()
                .tint(.blue)
        }
    }

    private func sliderRow(_ title: String, value: Binding<Float>,
                           range: ClosedRange<Float>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Text(String(format: "%.2f", value.wrappedValue))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
        }
    }

    private func stepperRow(_ title: String, value: Int, range: ClosedRange<Int>, step: Int,
                            format: (Int) -> String, change: @escaping (Int) -> Void) -> some View {
        HStack {
            Text(title).font(.subheadline)
            Spacer()
            Button {
                change(max(range.lowerBound, value - step))
            } label: {
                Image(systemName: "minus.circle.fill").foregroundStyle(.blue)
            }
            .buttonStyle(.plain)
            Text(format(value)).font(.caption).foregroundStyle(.secondary)
                .frame(minWidth: 52)
            Button {
                change(min(range.upperBound, value + step))
            } label: {
                Image(systemName: "plus.circle.fill").foregroundStyle(.blue)
            }
            .buttonStyle(.plain)
        }
    }

    private func rangeRow(_ title: String, value: Double, range: ClosedRange<Double>,
                          set: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Text(String(format: "%.1f", value)).font(.caption).foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { value }, set: set), in: range)
        }
    }
}
