import SwiftUI

struct FloatingChatTools: View {
    @AppStorage("chatTools.translationX") private var translationX = 1.0
    @AppStorage("chatTools.translationY") private var translationY = 0.72
    @AppStorage("chatTools.inventoryX") private var inventoryX = 1.0
    @AppStorage("chatTools.inventoryY") private var inventoryY = 0.92

    let translation: () -> Void
    let inventory: () -> Void

    var body: some View {
        GeometryReader { geometry in
            if geometry.size.height > 140 && geometry.size.width > 140 {
                FloatingChatButton(title: "Công cụ dịch", icon: "translate", color: .vruBlue,
                                   size: geometry.size, x: $translationX, y: $translationY,
                                   otherX: inventoryX, otherY: inventoryY, action: translation)
                FloatingChatButton(title: "Kho phòng", icon: "building.2", color: .vruBlue,
                                   size: geometry.size, x: $inventoryX, y: $inventoryY,
                                   otherX: translationX, otherY: translationY, action: inventory)
            }
        }
    }
}

private struct FloatingChatButton: View {
    let title: String
    let icon: String
    let color: Color
    let size: CGSize
    @Binding var x: Double
    @Binding var y: Double
    let otherX: Double
    let otherY: Double
    let action: () -> Void
    @GestureState private var movement: CGSize = .zero

    private let inset: CGFloat = 32

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 48, height: 48)
                .background(.regularMaterial, in: Circle())
                .overlay { Circle().strokeBorder(color.opacity(0.24)) }
                .shadow(color: .black.opacity(0.13), radius: 6, y: 3)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .position(point(with: movement))
        .simultaneousGesture(
            DragGesture(minimumDistance: 10)
                .updating($movement) { drag, value, _ in value = drag.translation }
                .onEnded { drag in
                    var target = point(with: drag.translation)
                    let other = point(x: otherX, y: otherY)
                    if hypot(target.x - other.x, target.y - other.y) < 54 {
                        target.y = other.y - inset >= 54 ? other.y - 54 : other.y + 54
                    }
                    x = Double((target.x - inset) / (size.width - 2 * inset))
                    y = Double((target.y - inset) / (size.height - 2 * inset)).clampedToUnit
                }
        )
    }

    private func point(with delta: CGSize) -> CGPoint {
        let start = point(x: x, y: y)
        return CGPoint(x: min(max(inset, start.x + delta.width), size.width - inset),
                       y: min(max(inset, start.y + delta.height), size.height - inset))
    }

    private func point(x: Double, y: Double) -> CGPoint {
        CGPoint(x: inset + CGFloat(x.clampedToUnit) * (size.width - 2 * inset),
                y: inset + CGFloat(y.clampedToUnit) * (size.height - 2 * inset))
    }
}

private extension Double {
    var clampedToUnit: Double { min(1, max(0, self)) }
}
