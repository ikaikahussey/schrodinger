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
        // No perspective: with it, a mark near one rim (the mode switch's arrowhead) swings toward the eye in the second
        // half of the turn and looks larger there than in the first.
        .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0)
    }
}

enum FlipFace {
    /// Which side of a coin turned by `angle` degrees faces out.
    nonisolated static func isBack(_ angle: Double) -> Bool { cos(angle * .pi / 180) < 0 }
}

/// An arrow bent round the inside of a circle, clockwise, from the upper right to its head at the top.
struct RimArrow: Shape {
    var lineWidth: CGFloat = 2
    /// How far the arrow, its head included, stays inside the circle's edge.
    var inset: CGFloat = 1.5

    /// Where the line starts and ends, in degrees clockwise from the right. The head goes on from the end.
    nonisolated static let start: Double = -25
    nonisolated static let end: Double = 268
    /// The head's length and half its width, in line widths.
    nonisolated static let headLength: CGFloat = 3.2
    nonisolated static let headHalf: CGFloat = 1.8

    /// The radius of the line's middle. The head is wider than the line: it is what must stay inside the edge.
    nonisolated func radius(in rect: CGRect) -> CGFloat {
        min(rect.width, rect.height) / 2 - inset - Self.headHalf * lineWidth
    }

    nonisolated func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let radius = self.radius(in: rect)
        let line = Path { p in
            p.addArc(center: c, radius: radius, startAngle: .degrees(Self.start), endAngle: .degrees(Self.end), clockwise: false)
        }
        let body = line.strokedPath(StrokeStyle(lineWidth: lineWidth, lineCap: .round))
        // The head follows the circle: its point is on it, a head's length further round.
        func at(_ degrees: Double, _ r: CGFloat) -> CGPoint {
            let a = degrees * .pi / 180
            return CGPoint(x: c.x + r * CGFloat(cos(a)), y: c.y + r * CGFloat(sin(a)))
        }
        let half = Self.headHalf * lineWidth
        let turn = Double(Self.headLength * lineWidth / radius) * 180 / .pi
        let head = Path { p in
            p.addLines([at(Self.end, radius + half), at(Self.end + turn, radius), at(Self.end, radius - half)])
            p.closeSubpath()
        }
        // Joined into one outline: added to the same path, the overlap of the two could cancel out and leave a notch.
        return body.union(head)
    }
}
