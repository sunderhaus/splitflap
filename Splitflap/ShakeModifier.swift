import SwiftUI

/// Applies a brief horizontal shake plus a red tint flash to the modified
/// view each time `trigger` increments. Used in cursor compose mode to
/// signal that a typed character is not part of the Vestaboard set.
struct ShakeModifier: ViewModifier {
    let trigger: Int

    @State private var offset: CGFloat = 0
    @State private var flashOpacity: Double = 0

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .overlay(
                Color.red
                    .opacity(flashOpacity)
                    .allowsHitTesting(false)
            )
            .onChange(of: trigger) { _, _ in
                runShake()
            }
    }

    private func runShake() {
        let total = 0.28
        let bumpDuration = total / 4

        flashOpacity = 0.18
        withAnimation(.easeOut(duration: total)) {
            flashOpacity = 0
        }

        // Four-step shake: -6, +6, -3, 0
        withAnimation(.linear(duration: bumpDuration)) {
            offset = -6
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + bumpDuration) {
            withAnimation(.linear(duration: bumpDuration)) {
                offset = 6
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + bumpDuration * 2) {
            withAnimation(.linear(duration: bumpDuration)) {
                offset = -3
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + bumpDuration * 3) {
            withAnimation(.linear(duration: bumpDuration)) {
                offset = 0
            }
        }
    }
}

extension View {
    func shake(on trigger: Int) -> some View {
        modifier(ShakeModifier(trigger: trigger))
    }
}
