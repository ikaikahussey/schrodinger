import SwiftUI
import SwiftData

/// An item's text, typed in its own Console tile: the tile stays where it is among the others and its title is a text
/// field. Return, Esc, the nav's checkmark or a tap elsewhere puts the keyboard away; what was typed is saved
/// however the typing ends, and an item left with nothing in it is removed.
struct TileTitleField: View {
    let node: Node
    let store: Store
    var focused: FocusState<UUID?>.Binding
    @Binding var editRequest: UUID?
    /// Counts up when the outline asks for everything typed to be saved (`Selection.saveRequest`).
    let saveRequest: Int
    /// The item has something besides its text (children, files, a date…), so it stays even with no text.
    let holdsMore: Bool
    /// Typing is over: put the keyboard away.
    let onDone: () -> Void
    /// Command-Return: a new item after this one.
    let onNew: () -> Void
    @State private var title = ""
    /// The text differs from the item's: there is something to save.
    @State private var typed = false

    /// SwiftData traps when a deleted model's attributes are read.
    private var gone: Bool { node.isDeleted || node.modelContext == nil }

    var body: some View {
        TextField("", text: $title, axis: .vertical)
            .textFieldStyle(.plain)
            .multilineTextAlignment(.leading)
            .focused(focused, equals: node.id)
            .accessibilityLabel("Item text")
            .onAppear {
                if !gone { title = node.title }
                claim()
            }
            .onChange(of: title) { old, now in changed(from: old, to: now) }
            .onChange(of: focused.wrappedValue) { old, now in
                if now == node.id && editRequest == node.id { editRequest = nil }
                if old == node.id && now != node.id { save() }
            }
            .onChange(of: saveRequest) { _, _ in save() }
            .onSubmit { save(); onDone() }
            .onDisappear { settle() }
            #if os(macOS)
            .onKeyPress(.escape) { save(); onDone(); return .handled }
            #endif
            .background { newItemShortcut }
    }

    private var newItemShortcut: some View {
        Button("New Item After") { save(); onNew() }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            .buttonStyle(.plain)
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// Moves the keyboard into the field (once more if it was not on screen yet).
    private func claim() {
        let id = node.id
        Task { @MainActor in
            await Task.yield()
            focused.wrappedValue = id
            try? await Task.sleep(for: .milliseconds(150))
            if editRequest == id && focused.wrappedValue != id { focused.wrappedValue = id }
        }
    }

    /// Return ends the typing. Several lines pasted are joined into one, except list lines, which become children.
    private func changed(from old: String, to now: String) {
        guard !gone else { return }
        typed = now != node.title
        guard now.contains("\n") else { return }
        if let kept = NodeRow.returnTyped(from: old, to: now) {
            save(kept); onDone()
            return
        }
        let lines = now.components(separatedBy: "\n")
        let (rest, items) = ListText.extract(from: lines.dropFirst().joined(separator: "\n"), includeLastLine: true)
        let head = items.isEmpty ? lines[0] : ListText.item(lines[0])?.title ?? lines[0]
        title = ([head] + rest.components(separatedBy: "\n")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        var trail: [(indent: Int, id: UUID)] = []
        store.addListChildren(items, to: node, trail: &trail)
    }

    private func save(_ text: String? = nil) {
        guard !gone, typed || text != nil else { return }
        title = store.setTitle(typed: text ?? title, on: node)
        typed = false
    }

    /// The field has gone: save what was typed, and remove the item if there is nothing in it at all.
    private func settle() {
        save()
        guard !gone, !holdsMore, OutlineView.nothingTyped(title: node.title, note: node.notes, storedNote: node.goal),
              store.children(of: node.id).isEmpty else { return }
        store.delete(node, keepChildren: false)
        store.save()
    }
}
