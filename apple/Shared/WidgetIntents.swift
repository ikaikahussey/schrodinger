import AppIntents

/// Checks an item off (or marks it not done) from a widget's mark. Compiled into the app and the widget.
///
/// The widget shows the change at once and leaves it for the app (see `WidgetVault.enqueue`). On iPhone and iPad the
/// intent is also a Live Activity intent, which has the system run it in the app's own process where it can: there the
/// change goes straight into the outline (and to the user's other devices). Where it runs in the widget, the app
/// applies it the next time it runs (opened, or woken in the background).
struct ToggleItemDoneIntent: AppIntent {
    static let title: LocalizedStringResource = "Check Off Item"
    static let description = IntentDescription("Checks an item off in Schrodinger's Tasks, or marks it not done.")
    static let isDiscoverable = false
    static let openAppWhenRun = false

    @Parameter(title: "Item") var itemID: String
    @Parameter(title: "Done") var done: Bool

    init() {}
    init(itemID: UUID, done: Bool) {
        self.itemID = itemID.uuidString
        self.done = done
    }

    func perform() async throws -> some IntentResult {
        guard let id = UUID(uuidString: itemID) else { return .result() }
        WidgetVault.enqueue(WidgetOp(kind: done ? .setDone : .setNotDone, itemID: id))
        #if !WIDGET_EXTENSION
        await WidgetPublisher.applyPendingAndPublish()
        #endif
        return .result()
    }
}

#if os(iOS)
extension ToggleItemDoneIntent: LiveActivityIntent {}
#endif
