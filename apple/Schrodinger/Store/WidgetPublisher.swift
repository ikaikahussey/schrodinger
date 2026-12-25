import Foundation
import SwiftData
import SwiftUI
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Keeps the Home Screen and Lock Screen widgets current (iPhone and iPad): after each save it writes a snapshot of the
/// outline where the widget reads it, and it applies the changes made on the widget (items checked off) to the outline.
/// See `WidgetVault` for how the two share data. On the Mac there is no widget and this does nothing.
@MainActor
enum WidgetPublisher {
    private static var observer: (any NSObjectProtocol)? = nil
    private static var pending: Task<Void, Never>? = nil

    /// Called once at launch: brings in what was done on the widget and publishes after every save from then on.
    static func start() {
        #if os(iOS)
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { schedule() }
        }
        applyPendingAndPublish()
        #endif
    }

    /// Publishes a moment after the last of a burst of saves (typing saves often).
    static func schedule() {
        pending?.cancel()
        pending = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            applyPendingAndPublish()
        }
    }

    /// Applies the widget's changes to the outline, then writes a fresh snapshot and asks the widgets to redraw if it
    /// changed.
    static func applyPendingAndPublish(container: ModelContainer = AppData.container) {
        #if os(iOS)
        let store = Store(container.mainContext)
        applyPending(store)
        Appearance.shared.refreshDay()   // the day's palette, also when iOS wakes the app in the background
        var next = snapshot(of: store, levelColors: levelColorHexes())
        let look = Appearance.shared
        next.display = look.displayMode.rawValue
        next.tileShape = look.tileShape.rawValue
        next.darkTheme = look.colorScheme == .dark
        next.canvas = look.suite?.canvas
        next.typeface = typeface(look.font)
        if var old = WidgetVault.snapshot() {
            old.generated = next.generated
            if old == next { return }
        }
        next.generated = Date()
        WidgetVault.saveSnapshot(next)
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
        #endif
    }

    /// Applies the changes made on the widget that are waiting. Returns how many items changed.
    @discardableResult
    static func applyPending(_ store: Store) -> Int {
        let ops = WidgetVault.pendingOps()
        guard !ops.isEmpty else { return 0 }
        let changed = apply(ops, to: store)
        // Only the changes read here are cleared: one made on the widget meanwhile stays for the next round.
        WidgetVault.savePendingOps(WidgetVault.pendingOps().filter { !ops.contains($0) })
        return changed
    }

    /// Applies changes to the outline and saves. An item that is gone is skipped; one already as the change wants it is
    /// left alone. Returns how many items changed.
    @discardableResult
    static func apply(_ ops: [WidgetOp], to store: Store) -> Int {
        var changed = 0
        for op in ops.sorted(by: { $0.at < $1.at }) {
            guard let n = store.node(op.itemID) else { continue }
            let done = op.kind == .setDone
            guard (n.state == .done) != done else { continue }
            store.update(n, detail: done ? "checked off on the widget" : "marked not done on the widget") { $0.state = done ? .done : .todo }
            changed += 1
        }
        if changed > 0 { store.save() }
        return changed
    }

    /// The outline as the widget reads it: the outline in order, depth first, then the quick notes.
    static func snapshot(of store: Store, levelColors: [String] = []) -> WidgetSnapshot {
        let all = store.allNodes()
        var byParent: [UUID?: [Node]] = [:]
        for n in all { byParent[n.parentID, default: []].append(n) }
        let itemKind = Attachment.Kind.item.rawValue
        let files = (try? store.ctx.fetch(FetchDescriptor<Attachment>(predicate: #Predicate { $0.kindRaw != itemKind }))) ?? []
        var fileCount: [UUID: Int] = [:]
        var linkCount: [UUID: Int] = [:]
        for f in files { fileCount[f.nodeID, default: 0] += 1 }
        let itemKind2 = Attachment.Kind.item.rawValue
        let links = (try? store.ctx.fetch(FetchDescriptor<Attachment>(predicate: #Predicate { $0.kindRaw == itemKind2 }))) ?? []
        for l in links {
            linkCount[l.nodeID, default: 0] += 1
            if let other = l.linkedID { linkCount[other, default: 0] += 1 }
        }

        let colors = store.itemColors()
        var items: [WidgetItem] = []
        var seen: Set<UUID> = []
        func walk(_ parent: UUID?) {
            for n in byParent[parent] ?? [] {
                guard items.count < WidgetSnapshot.maxItems, !seen.contains(n.id) else { continue }
                seen.insert(n.id)
                let title = n.title.trimmingCharacters(in: .whitespacesAndNewlines)
                items.append(WidgetItem(
                    id: n.id, parent: n.parentID, title: String(title.prefix(WidgetSnapshot.maxTitle)),
                    state: n.stateRaw, due: n.due, holder: n.assigneeRaw, collapsed: n.collapsed,
                    childCount: byParent[n.id]?.count ?? 0,
                    hasNotes: !n.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    attachmentCount: (fileCount[n.id] ?? 0) + ((n.artifact ?? "").isEmpty ? 0 : 1),
                    linkCount: linkCount[n.id] ?? 0,
                    color: colors[n.id]))
                walk(n.id)
            }
        }
        walk(nil)
        walk(Node.quickNotesID)
        return WidgetSnapshot(items: items, levelColors: levelColors, truncated: max(0, all.count - items.count))
    }

    /// The typeface as the widget names it (`WidgetSnapshot.typeface`).
    static func typeface(_ f: AppFontFamily) -> String? {
        switch f {
        case .system: nil
        case .rounded, .condensed: f.rawValue
        default: f.familyName
        }
    }

    /// The color scheme's level colors as hex. A gray is "": the widget uses its text color,
    /// which follows light and dark.
    static func levelColorHexes() -> [String] {
        if let suite = Appearance.shared.suite { return suite.items }   // its page color comes with it, so grays read
        return Appearance.shared.current.contexts.map { c in
            let r = c.resolve(in: EnvironmentValues())
            let (red, green, blue) = (Double(r.red), Double(r.green), Double(r.blue))
            let mx = max(red, green, blue), mn = min(red, green, blue)
            if mx == 0 || (mx - mn) / mx < 0.08 { return "" }
            func byte(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
            return String(format: "%02X%02X%02X", byte(red), byte(green), byte(blue))
        }
    }
}
