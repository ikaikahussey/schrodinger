import SwiftUI
import SwiftData

/// A to-do's check box, wherever the item is shown outside its own row or tile (lists, boxes, sheets). Draws nothing for
/// an item that is not a to-do.
struct TodoBox: View {
    let node: Node
    var size: CGFloat = 16
    var color: Color = .ink
    /// How wide and tall it takes a tap.
    var touch: CGFloat = 32
    @Environment(\.modelContext) private var ctx

    static func symbol(_ checked: Bool) -> String { checked ? "checkmark.square.fill" : "square" }
    static func label(_ checked: Bool) -> String { checked ? "Done" : "Not done" }

    var body: some View {
        // Reading a deleted model traps.
        if !node.isDeleted, node.modelContext != nil, node.isTodo {
            let checked = node.isChecked
            Button {
                let store = Store(ctx)
                withAnimation(.snappy(duration: 0.2)) { _ = store.setChecked(node, !checked) }
                store.save()
            } label: {
                Image(systemName: Self.symbol(checked))
                    .font(.system(size: size, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: touch, height: touch)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(checked ? "Uncheck" : "Check off")
            .accessibilityLabel(Self.label(checked))
            .accessibilityHint(checked ? "Clears the check box" : "Checks the item off")
        }
    }
}
