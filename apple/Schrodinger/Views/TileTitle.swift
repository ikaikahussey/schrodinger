import SwiftUI

// A title on a Console tile, and the shorter one offered when it does not fit (Harness/TitleSuggestions.swift).

/// The shorter title a tile offers, and the space kept for it on the tile.
struct TileTitleOffer {
    /// The title it was made for.
    let title: String
    let text: String
    let bounds: Anchor<CGRect>
}

/// Carries the offer out of the tile, which is itself a button, so that its buttons are laid over the tile.
struct TileTitleOfferKey: PreferenceKey {
    static var defaultValue: TileTitleOffer? { nil }
    static func reduce(value: inout TileTitleOffer?, nextValue: () -> TileTitleOffer?) { value = value ?? nextValue() }
}

/// The title, in as many lines as it has room for. If that cuts it short, a title that fits is asked for, and room
/// for the offer is kept under it.
struct TileTitle: View {
    let nodeID: UUID
    let title: String
    let done: Bool
    /// All the room there is for the title, the offer's included.
    @State private var room = CGSize.zero
    /// The height each text would take in full at this width.
    @State private var heights: [String: CGFloat] = [:]

    /// What decides whether to ask: when it changes, the wait starts over.
    private struct Ask: Equatable { var title: String; var limit: Int? }

    var body: some View {
        let on = Appearance.shared.suggestTitles
        let options = on ? TitleSuggestions.shared.options(for: nodeID, title: title) : []
        let height = heights[title] ?? 0
        let cut = on && room.height > 0 && !TileTitleFit.fits(height, room: room.height)
        let offer = cut && room.height >= TileTitleBar.minRoom ? TileTitleFit.best(options, heights: heights, room: room.height) : nil
        let ask = Ask(title: title, limit: cut ? TileTitleFit.limit(count: title.count, height: height, room: room.height) : nil)
        VStack(alignment: .leading, spacing: TileTitleBar.gap) {
            Text(title).strikethrough(done)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if let offer {
                Color.clear.frame(height: TileTitleBar.height)
                    .anchorPreference(key: TileTitleOfferKey.self, value: .bounds) { TileTitleOffer(title: title, text: offer, bounds: $0) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0 }
        .background(alignment: .topLeading) { if on { measures([title] + options.filter { $0 != title }) } }
        .task(id: ask) {
            guard let limit = ask.limit else { return }
            // Not while the tile is being resized or the page is on its way past.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            TitleSuggestions.shared.ask(nodeID, title: title, limit: limit)
        }
    }

    /// Each text laid out in full, unseen, to know its height.
    private func measures(_ texts: [String]) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(texts, id: \.self) { t in
                Text(t).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[t] = $0 }
            }
        }
        .hidden()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The offer on the tile: tap the title to use it, the x to turn it down.
struct TileTitleBar: View {
    static let height: CGFloat = 30
    static let gap: CGFloat = 4
    /// The least room for a title and the offer: a line of the title stays in view.
    static let minRoom: CGFloat = height + gap + 20

    let text: String
    let accept: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: accept) {
                Text("\(Image(systemName: "sparkle")) \(text)")
                    .lineLimit(2).minimumScaleFactor(0.8)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(.leading, 6)
                    .contentShape(Rectangle())
            }
            .help("Use this shorter title. The full text goes in the notes.")
            .accessibilityLabel("Use shorter title: \(text)")
            .accessibilityHint("The full text goes in the notes")
            Button(action: dismiss) {
                Image(systemName: "xmark").frame(width: 28).frame(maxHeight: .infinity).contentShape(Rectangle())
            }
            .help("Keep the title as it is")
            .accessibilityLabel("Dismiss shorter title")
        }
        .buttonStyle(.plain)
        .font(.system(.caption2, design: .default, weight: .bold).width(.condensed))
        .foregroundStyle(Color.ink)
        .background(Color.canvas.opacity(0.85), in: RoundedRectangle(cornerRadius: 6))
        .onPageColor()
    }
}
