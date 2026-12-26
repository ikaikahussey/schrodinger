import SwiftUI

/// Two faces back to back, turned about the upright axis like a coin: `front` faces out at 0 degrees, `back` at 180.
/// Animate `angle` and it turns over, narrowing to its edge and widening again, the faces changing places when it is edge-on.
struct FlipCoin<Front: View, Back: View>: View, Animatable {
    var angle: Double
    @ViewBuilder let front: () -> Front
    @ViewBuilder let back: () -> Back

    nonisolated var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    var body: some View {
        let backOut = FlipFace.isBack(angle)
        ZStack {
            front().opacity(backOut ? 0 : 1)
            // Turned round itself, so that it reads the right way when the coin is over.
            back().rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0)).opacity(backOut ? 1 : 0)
        }
        // No perspective: with it, a mark near one rim (the mode switch's arrows) swings toward the eye in the second
        // half of the turn and looks larger there than in the first.
        .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0)
    }
}

enum FlipFace {
    /// Which side of a coin turned by `angle` degrees faces out.
    nonisolated static func isBack(_ angle: Double) -> Bool { cos(angle * .pi / 180) < 0 }
}
