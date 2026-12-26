import SwiftUI

/// The search bar: one block in the nav's look (page color with a wash of the text color, everything on it in the
/// text color). What is on besides the text (a filter, a saved view's tag) stands at the start of the field as a
/// token with a ×. While a word is typed, the saved views, tags and filters it begins to name show in a row inside
/// the bar, above the field; with nothing to offer the bar is the field alone.
struct SearchBar: View {
    /// A filter or tag that is on.
    struct Token: Identifiable {
        let id: String
        var icon: String? = nil
        let label: String
        let remove: () -> Void
    }
    /// Something the word being typed could stand for (see `SearchSuggestion`).
    struct Choice: Identifiable {
        let id: String
        var icon: String? = nil
        let label: String
        /// How many items it shows, where that is counted.
        var count: Int? = nil
        let spoken: String
        let pick: () -> Void
        /// Saved views only: held or right-clicked.
        var rename: (() -> Void)? = nil
        var delete: (() -> Void)? = nil
    }

    @Binding var text: String
    let focused: FocusState<Bool>.Binding
    let prompt: String
    let tokens: [Token]
    let choices: [Choice]
    let clear: () -> Void

    /// Height of the field; with the corner radius half of it, the bar alone is a capsule.
    static let height: CGFloat = 44

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !choices.isEmpty { choiceRow.transition(.opacity) }
            field
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { shape.fill(Color.canvas).overlay { shape.fill(Color.ink.opacity(0.1)) } }
        .clipShape(shape)
        .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
        .animation(.snappy(duration: 0.18), value: choices.map(\.id))
        .animation(.snappy(duration: 0.18), value: tokens.map(\.id))
    }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Self.height / 2) }

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .bold)).foregroundStyle(Color.ink.opacity(0.5))
                .frame(width: 24, height: Self.height)
                .accessibilityHidden(true)
            ForEach(tokens) { token($0) }
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(PanelPalette.label(.subheadline)).foregroundStyle(Color.ink).tint(Color.ink)
                .focused(focused)
                .submitLabel(.search)
                .onSubmit { focused.wrappedValue = false }
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .accessibilityLabel("Search")
            // Turns off everything the bar holds and puts it away.
            Button(action: clear) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(Color.ink.opacity(0.7))
                    .frame(width: 32, height: Self.height).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Clear search")
        }
        .padding(.leading, 12).padding(.trailing, 6)
        .contentShape(Rectangle())
        .onTapGesture { focused.wrappedValue = true }
    }

    /// In the color chosen for selected tags and filters (Settings ▸ Appearance). Tap it to turn it off.
    private func token(_ t: Token) -> some View {
        let fill = PanelPalette.selected
        return Button(action: t.remove) {
            HStack(spacing: 5) {
                if let icon = t.icon { Image(systemName: icon).font(.system(size: 11, weight: .bold)) }
                Text(t.label).font(PanelPalette.label(.subheadline)).lineLimit(1)
                Image(systemName: "xmark").font(.system(size: 8, weight: .heavy)).opacity(0.7)
            }
            .foregroundStyle(PanelPalette.text(on: fill))
            .padding(.horizontal, 10).frame(height: 28)
            .background { Capsule().fill(fill) }
            .frame(height: Self.height).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("\(t.label), on")
        .accessibilityHint("Turns it off")
    }

    private var choiceRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) { ForEach(choices) { choice($0) } }
                .padding(.horizontal, 10)
        }
        .padding(.top, 8)
    }

    @ViewBuilder private func choice(_ c: Choice) -> some View {
        let button = Button(action: c.pick) {
            HStack(spacing: 5) {
                if let icon = c.icon { Image(systemName: icon).font(.system(size: 11, weight: .bold)) }
                Text(c.label).font(PanelPalette.label(.subheadline)).lineLimit(1)
                if let n = c.count { Text("\(n)").font(PanelPalette.label(.caption)).monospacedDigit().opacity(0.6) }
            }
            .foregroundStyle(Color.ink)
            .padding(.horizontal, 12).frame(height: 34)
            .background { Capsule().fill(Color.canvas).overlay { Capsule().strokeBorder(Color.ink.opacity(0.12), lineWidth: 1) } }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(c.spoken)
        if let rename = c.rename, let delete = c.delete {
            button.contextMenu {
                Button(action: rename) { Label("Rename\u{2026}", systemImage: "pencil") }
                Button(role: .destructive, action: delete) { Label("Delete", systemImage: "trash") }
            }
        } else { button }
    }
}
