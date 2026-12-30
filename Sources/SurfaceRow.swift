import SwiftUI

/// 无定时器、无嵌套延时闭包：右滑露出红底「删除」，松手即移除，
/// 由 SwiftUI 自己完成视图生命周期管理，避免异步闭包捕获 View 状态导致卡死。
struct SurfaceRow: View {
    @ObservedObject var store: PlotStore
    let item: SurfaceInput

    @State private var offset: CGFloat = 0

    private var color: Color { Color(hex: item.colorHex) }

    var body: some View {
        ZStack(alignment: .leading) {
            deleteBackground
            rowContent
                .offset(x: offset)
        }
        .frame(height: 44)
        .clipped()
        .gesture(
            DragGesture(minimumDistance: 12)
                .onChanged { v in
                    if v.translation.width > 0 {
                        offset = min(104, v.translation.width)
                    }
                }
                .onEnded { v in
                    if v.translation.width > 66 {
                        withAnimation(.easeOut(duration: 0.2)) {
                            store.remove(item.id)
                        }
                    } else {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            offset = 0
                        }
                    }
                }
        )
    }

    private var deleteBackground: some View {
        HStack(spacing: 6) {
            Image(systemName: "trash")
                .font(.system(size: 13, weight: .semibold))
            Text("删除")
                .font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(.white)
        .padding(.leading, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [Color(red: 0.93, green: 0.25, blue: 0.26),
                                    Color(red: 0.82, green: 0.16, blue: 0.18)],
                           startPoint: .leading, endPoint: .trailing)
        )
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .opacity(offset > 4 ? 1 : 0)
    }

    private var rowContent: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 9, height: 9)
                .shadow(color: color.opacity(0.45), radius: 3)

            Text("z =")
                .font(.system(size: 13, weight: .medium, design: .serif))
                .foregroundStyle(.secondary)

            Text(item.expr)
                .font(.system(size: 14, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(item.visible ? Color.primary : Color.secondary.opacity(0.55))
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                store.toggleVisible(item.id)
            } label: {
                Image(systemName: item.visible ? "eye" : "eye.slash")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(.easeOut(duration: 0.2)) { store.remove(item.id) }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 11)
        .frame(height: 42)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.white.opacity(0.5), lineWidth: 0.9)
        )
    }
}

extension Color {
    init(hex: String) {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let v = UInt32(s, radix: 16) ?? 0x1f77b4
        self.init(red: Double((v >> 16) & 255) / 255,
                  green: Double((v >> 8) & 255) / 255,
                  blue: Double(v & 255) / 255)
    }
}
