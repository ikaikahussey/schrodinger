import SwiftUI

/// The palette button's box: the scheme's colors as swatches, each drawn as the item would look in it (its status and
/// holder change a color's strength), and Automatic, the color of the item's place in the outline.
struct ItemColorPicker: View {
    let node: Node
    /// The palette place picked for the item; nil: automatic.
    let picked: Int?
    let onPick: (Int?) -> Void

    private static let columns = Array(repeating: GridItem(.fixed(44), spacing: 4), count: 4)

    var body: some View {
        // Reading a deleted model traps; the box can render once more after the item goes.
        if node.isDeleted || node.modelContext == nil { EmptyView() } else { content }
    }

    private var content: some View {
        let look = Appearance.shared
        let current = picked.map { look.paletteChoice(for: $0) }
        return VStack(spacing: 8) {
            LazyVGrid(columns: Self.columns, spacing: 4) {
                ForEach(Array(look.paletteChoices.enumerated()), id: \.element) { i, place in
                    swatch(look.itemColor(depth: 0, state: node.isProject ? .todo : node.state, assignee: node.isProject ? .human : node.assignee, picked: place),
                           on: current == place, label: "Color \(i + 1)") { onPick(place) }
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
        .frame(width: 188)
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
