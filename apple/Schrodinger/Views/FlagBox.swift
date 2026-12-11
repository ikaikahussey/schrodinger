import SwiftUI
import SwiftData

// Items the AI flagged for deletion (see FlagBrief). The AI deletes nothing: each flagged item is listed, with the
// AI's reason, in a box at the bottom of the outline, above the box of results to review, and the owner deletes it
// or keeps it there: one at a time, the ones picked, or all of them at once. Like the other boxes, it can be pushed
// off the bottom of the screen.

/// One flagged item, as the box lists it.
struct FlaggedItem: Identifiable, Equatable {
    /// The flag's id.
    let id: UUID
    let nodeID: UUID
    let title: String
    /// Why the AI thinks it can go.
    let reason: String
    /// How many items are under it. They go with it.
    let under: Int

    /// The open flags as rows, newest first. A flag whose item is gone is left out.
    @MainActor static func items(from proposals: [Proposal], store s: Store) -> [FlaggedItem] {
        var out: [FlaggedItem] = []
        var seen = Set<UUID>()
        for p in proposals.sorted(by: { $0.createdAt > $1.createdAt }) {
            // Reading a deleted model traps; the list can be built once more after a flag is closed.
            if p.isDeleted || p.modelContext == nil { continue }
            guard p.type == .delete, p.status == .open, let id = p.nodeID, !seen.contains(id), let n = s.node(id), !n.isDeleted else { continue }
            seen.insert(id)
            out.append(FlaggedItem(id: p.id, nodeID: id, title: n.title, reason: p.summary, under: s.descendants(of: id).count))
        }
        return out
    }
}

/// The box at the bottom of the outline: items flagged for deletion, newest first. Tap one to go to its item. The
/// trash deletes the item (History keeps it, and it can be brought back from there); the other button keeps it and
/// closes the flag. The circle at the start of a row picks it: the header's DELETE and KEEP then act on the picked
/// rows, and on every row when none is picked. Deleting more than one item, or one with items under it, asks first.
/// Dragging its header down (or tapping the chevron) pushes the box off screen, where `FlagTab` stands in.
struct FlagBox: View {
    let items: [FlaggedItem]
    let onOpen: (UUID) -> Void
    /// Delete these flagged items (the flags' ids).
    let onDelete: ([UUID]) -> Void
    /// Keep these flagged items (the flags' ids).
    let onKeep: ([UUID]) -> Void
    let onPush: () -> Void
    private let rowHeight: CGFloat = 46
    /// How far the box has been dragged down.
    @GestureState private var pull: CGFloat = 0
    /// The rows picked for the header's DELETE and KEEP (flags' ids).
    @State private var picked: Set<UUID> = []
    /// What the box is asking about before it deletes: several items, or one with items under it.
    @State private var asking: [FlaggedItem] = []

    /// What the header's buttons act on: the picked rows, or every row when none is picked.
    private var targets: [FlaggedItem] {
        let chosen = items.filter { picked.contains($0.id) }
        return chosen.isEmpty ? items : chosen
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: FlagTab.symbol).font(.system(size: 11, weight: .semibold)).padding(.leading, 6)
                Text("FLAGGED").font(PanelPalette.label(.caption2))
                Text("\(items.count)").font(PanelPalette.label(.caption2)).opacity(0.6)
                Spacer(minLength: 0)
                let anyPicked = items.contains { picked.contains($0.id) }
                let scope = anyPicked ? "\(targets.count)" : "ALL"
                Button { askToDelete(targets) } label: {
                    Text("DELETE \(scope)").font(PanelPalette.label(.caption2)).padding(.horizontal, 6).frame(height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(anyPicked ? "Delete the picked items" : "Delete every flagged item")
                .accessibilityLabel(anyPicked ? "Delete the \(targets.count) picked items" : "Delete all flagged items")
                Button { let ids = targets.map(\.id); picked = []; onKeep(ids) } label: {
                    Text("KEEP \(scope)").font(PanelPalette.label(.caption2)).padding(.horizontal, 6).frame(height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(anyPicked ? "Keep the picked items" : "Keep every flagged item")
                .accessibilityLabel(anyPicked ? "Keep the \(targets.count) picked items" : "Keep all flagged items")
                FieldIcon(systemImage: "chevron.down", width: 34, action: onPush).help("Push off screen").accessibilityLabel("Hide items flagged for deletion")
            }
            .foregroundStyle(Color.ink.opacity(0.55))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 6)
                .updating($pull) { v, s, _ in s = max(0, v.translation.height) }
                .onEnded { v in if v.translation.height > 30 || v.predictedEndTranslation.height > 120 { onPush() } })
            // Up to three rows show; more scroll.
            ScrollView {
                VStack(spacing: 0) { ForEach(items) { row($0) } }
            }
            .frame(height: CGFloat(min(items.count, 3)) * rowHeight)
        }
        .padding(.leading, 8).padding(.trailing, 4).padding(.bottom, 8)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 16).fill(Color.canvas)
                RoundedRectangle(cornerRadius: 16).fill(PanelPalette.field)
            }
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        }
        .padding(.horizontal, 12).padding(.bottom, 8)
        .offset(y: pull)
        .animation(.snappy(duration: 0.22), value: pull == 0)
        .confirmationDialog(Self.askTitle(asking), isPresented: Binding(get: { !asking.isEmpty }, set: { if !$0 { asking = [] } }), titleVisibility: .visible) {
            Button(asking.count == 1 ? "Delete All of These" : "Delete \(asking.count) Items", role: .destructive) {
                let ids = asking.map(\.id)
                asking = []; picked = []
                onDelete(ids)
            }
            Button("Cancel", role: .cancel) { asking = [] }
        } message: {
            Text(Self.askMessage(asking))
        }
    }

    /// Deletes at once when it is one item with nothing under it; otherwise asks first.
    private func askToDelete(_ list: [FlaggedItem]) {
        if list.isEmpty { return }
        if list.count == 1 && list[0].under == 0 {
            picked.remove(list[0].id)
            onDelete([list[0].id])
        } else {
            asking = list
        }
    }

    /// What the box asks before deleting these.
    static func askTitle(_ list: [FlaggedItem]) -> String {
        guard let first = list.first else { return "" }
        if list.count > 1 { return "Delete \(list.count) flagged items?" }
        let name = first.title.isEmpty ? "this item" : "\u{201C}\(first.title)\u{201D}"
        return "Delete \(name) and the \(first.under) \(first.under == 1 ? "item" : "items") under it?"
    }
    static func askMessage(_ list: [FlaggedItem]) -> String {
        let under = list.reduce(0) { $0 + $1.under }
        let back = "Deleted items can be brought back from History."
        if list.count > 1 && under > 0 { return "The \(under) \(under == 1 ? "item" : "items") under them \(under == 1 ? "goes" : "go") too. " + back }
        return back
    }

    private func row(_ item: FlaggedItem) -> some View {
        let name = item.title.isEmpty ? "Untitled" : item.title
        let detail = Self.detail(item)
        let on = picked.contains(item.id)
        return HStack(spacing: 4) {
            FieldIcon(systemImage: on ? "checkmark.circle.fill" : "circle", on: on, width: 30) {
                if on { picked.remove(item.id) } else { picked.insert(item.id) }
            }
            .help(on ? "Unpick" : "Pick for DELETE or KEEP").accessibilityLabel(on ? "Unpick \(name)" : "Pick \(name)")
            Button { onOpen(item.nodeID) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(Appearance.shared.font.font(.footnote)).foregroundStyle(Color.ink).lineLimit(1)
                    Text(detail).font(Appearance.shared.font.font(.caption)).foregroundStyle(Color.ink.opacity(0.6)).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Flagged for deletion: \(name). \(detail)")
            .accessibilityHint("Opens the item")
            FieldIcon(systemImage: "trash", on: true, width: 34) { askToDelete([item]) }
                .help("Delete this item").accessibilityLabel("Delete \(name)")
            FieldIcon(systemImage: "flag.slash", width: 34) { picked.remove(item.id); onKeep([item.id]) }
                .help("Keep this item").accessibilityLabel("Keep \(name)")
        }
        .padding(.trailing, 6)
    }

    /// The line under a flagged item's title: the AI's reason, and how many items go with it.
    static func detail(_ item: FlaggedItem) -> String {
        var parts: [String] = []
        if !item.reason.isEmpty { parts.append(item.reason) }
        if item.under > 0 { parts.append("with \(item.under) \(item.under == 1 ? "item" : "items") under it") }
        return parts.isEmpty ? "Flagged by the AI" : parts.joined(separator: " \u{00B7} ")
    }
}

/// What is left on screen once the flag box has been pushed off: a small tab at the bottom edge with the number of
/// flagged items. Tap it, or drag it up, to bring the box back.
struct FlagTab: View {
    static let symbol = "flag"
    let count: Int
    let onPull: () -> Void

    var body: some View {
        Button(action: onPull) {
            HStack(spacing: 5) {
                Image(systemName: Self.symbol).font(.system(size: 11, weight: .semibold))
                Text("\(count)").font(PanelPalette.label(.caption2))
                Image(systemName: "chevron.up").font(.system(size: 9, weight: .bold)).opacity(0.6)
            }
            .foregroundStyle(PanelPalette.text(on: PanelPalette.rose))
            .padding(.horizontal, 12).frame(height: 30)
            .background { Capsule().fill(PanelPalette.rose).shadow(color: .black.opacity(0.12), radius: 4, y: 1) }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(DragGesture(minimumDistance: 6).onEnded { v in if v.translation.height < -12 { onPull() } })
        .padding(.leading, 12).padding(.bottom, 8)
        .help("Show items flagged for deletion").accessibilityLabel("Show items flagged for deletion, \(count)")
    }
}
