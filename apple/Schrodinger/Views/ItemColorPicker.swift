import SwiftUI

/// The palette button's box: the scheme's colors as swatches, each drawn as the item would look in it (its status and
/// holder change a color's strength), and Automatic, the color of the item's place in the outline.
struct ItemColorPicker: View {
    let node: Node
    /// The palette place picked for the item; nil: automatic.
    let picked: Int?
    let onPick: (Int?) -> Void

    /// The swatches' rows: one for up to five colors, two for up to ten (split evenly), five to a row beyond that. Low
    /// and wide, so the box fits beside a button near the top of the screen.
    nonisolated static func rows(_ places: [Int]) -> [[Int]] {
        let across = places.count <= 5 ? 5 : min(5, (places.count + 1) / 2)
        return stride(from: 0, to: places.count, by: across).map { Array(places[$0..<min($0 + across, places.count)]) }
    }

    var body: some View {
        // Reading a deleted model traps; the box can render once more after the item goes.
        if node.isDeleted || node.modelContext == nil { EmptyView() } else {
            // Room for all of it: as it is. Less (the keyboard is up, a short screen): it scrolls, never cut off.
            ViewThatFits(in: .vertical) {
                content
                ScrollView { content }
            }
        }
    }

    private var content: some View {
        let look = Appearance.shared
        let current = picked.map { look.paletteChoice(for: $0) }
        let rows = Self.rows(look.paletteChoices)
        let across = rows.map(\.count).max() ?? 0
        return VStack(spacing: 8) {
            // Not a lazy grid: the box takes its size from its content before a lazy one has drawn its rows.
            VStack(alignment: .leading, spacing: 4) {
                ForEach(rows, id: \.self) { row in
                    HStack(spacing: 4) {
                        ForEach(row, id: \.self) { place in
                            swatch(look.itemColor(depth: 0, state: node.isProject ? .todo : node.state, assignee: node.isProject ? .human : node.assignee, picked: place),
                                   on: current == place, label: "Color \(place + 1)") { onPick(place) }
                        }
                    }
                }
            }
            Button { onPick(nil) } label: {
                Label("Automatic", systemImage: picked == nil ? "checkmark" : "arrow.uturn.backward")
                    .font(PanelPalette.label(.subheadline))
                    .foregroundStyle(Color.ink)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .background(PanelPalette.field, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("The color of the item's place in the outline")
            .accessibilityAddTraits(picked == nil ? .isSelected : [])
        }
        .frame(width: max(188, CGFloat(across) * 48 - 4))
        .padding(12)
    }

    private func swatch(_ color: Color, on: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle().fill(color)
                .frame(width: 32, height: 32)
                .overlay { if on { Circle().strokeBorder(Color.ink, lineWidth: 2).padding(-4) } }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
