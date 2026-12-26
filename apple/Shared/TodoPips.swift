import SwiftUI

/// The open to-dos under an item, on its tile (the app's Console and the widget's): a small empty box for each. With
/// more than fit or can be taken in at a glance, three boxes and the number. Nothing when there are none. Drawn in the
/// foreground style, so in the ink chosen for the tile. On the right, over the number of items under it: a to-do's own
/// check box is on the left.
struct TodoPips: View {
    let count: Int
    var side: CGFloat = 8
    /// The most drawn one by one.
    static let most = 10

    /// How many open to-dos are under `id`, at every level below it (not the item itself).
    nonisolated static func open<Item>(under id: UUID, kids: [UUID?: [Item]], id itemID: (Item) -> UUID, isOpen: (Item) -> Bool) -> Int {
        var n = 0, next = [id], seen: Set<UUID> = [id]   // `seen`: a parent loop in bad data must not hang the view
        while let parent = next.popLast() {
            for c in kids[parent] ?? [] where seen.insert(itemID(c)).inserted {
                if isOpen(c) { n += 1 }
                next.append(itemID(c))
            }
        }
        return n
    }

    static func label(_ count: Int) -> String { "\(count) open \(count == 1 ? "to-do" : "to-dos") below" }

    var body: some View {
        if count > 0 {
            Group {
                if count <= Self.most {
                    ViewThatFits(in: .horizontal) { boxes(count); numbered }
                } else {
                    numbered
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityHidden(true)
        }
    }

    private var numbered: some View {
        HStack(spacing: 4) {
            boxes(3)
            Text("\(count)").font(.system(size: side + 3, weight: .bold).width(.condensed)).monospacedDigit()
                .fixedSize().frame(height: side)
        }
    }

    private func boxes(_ n: Int) -> some View {
        HStack(spacing: 3) {
            ForEach(0..<n, id: \.self) { _ in
                RoundedRectangle(cornerRadius: side / 4, style: .continuous).strokeBorder(lineWidth: 1.5).frame(width: side, height: side)
            }
        }
    }
}
