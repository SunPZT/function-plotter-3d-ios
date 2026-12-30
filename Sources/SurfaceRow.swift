import SwiftUI

struct SurfaceRow: View {
    @ObservedObject var store: PlotStore
    let item: SurfaceInput

    @State private var offset: CGFloat = 0
    @State private var deleting = false
    @State private var blurRadius: CGFloat = 0
    @State private var collapsed = false
    @State private var removed = false

    private var color: Color { Color(hex: item.colorHex) }

    var body: some View {
        ZStack(alignment: .leading) {
            deleteBackground
            rowContent
                .offset(x: offset)
                .blur(radius: blurRadius)
        }
        .frame(height: collapsed ? 0 : 44)
        .opacity(collapsed ? 0 : 1)
        .clipped()
        .simultaneousGesture(swipeGesture)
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
                withAnimation(.easeOut(duration: 0.18)) { store.toggleVisible(item.id) }
            } label: {
                Image(systemName: item.visible ? "eye" : "eye.slash")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)

            Button { startDelete() } label: {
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

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { v in
                guard !deleting, v.translation.width > 0 else { return }
                offset = min(104, v.translation.width)
            }
            .onEnded { v in
                guard !deleting else { return }
                if v.translation.width > 66 { startDelete() }
                else { withAnimation(.spring(response: 0.32, dampingFraction: 0.75)) { offset = 0 } }
            }
    }

    private func startDelete() {
        guard !deleting, !removed else { return }
        deleting = true
        withAnimation(.easeOut(duration: 0.20)) { offset = 104 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            guard self.deleting, !self.removed else { return }
            withAnimation(.easeInOut(duration: 0.26)) { self.blurRadius = 8 }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.52) {
            guard self.deleting, !self.removed else { return }
            withAnimation(.easeIn(duration: 0.24)) { self.collapsed = true }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.80) {
            guard self.deleting, !self.removed else { return }
            self.removed = true
            self.store.remove(self.item.id)
        }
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
