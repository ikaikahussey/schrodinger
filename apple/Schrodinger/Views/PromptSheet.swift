import SwiftUI
import SwiftData

/// Apply a prompt to an item. Opened from the prompt button in the item's field (and Apply a Prompt… in its menu).
/// Type what the AI should do with the item, or tap a saved prompt or a starter to put it in the field. Under the
/// field, choose where the result goes: onto the item as its result, or spun off as new items under it. Run sends
/// it; the AI's progress then shows on the item's row, like a hand-off's. The bookmark keeps the prompt in the field
/// for next time (with the choice of where its result goes); saved prompts sync with the rest of the data.
struct PromptSheet: View {
    /// The item the prompt is applied to.
    let nodeID: UUID
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(sort: [SortDescriptor(\WorkspaceFile.path)]) private var files: [WorkspaceFile]
    @State private var text = ""
    @State private var spinOff = false
    @FocusState private var typing: Bool
    private var store: Store { Store(ctx) }

    private var saved: [SavedPrompt] { SavedPrompt.all(in: files.filter { !$0.isDeleted && $0.modelContext != nil }) }
    private var ask: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// The prompt in the field is already saved, with the same choice of where its result goes.
    private var isSaved: Bool { saved.contains { SavedPrompt.key($0.text) == SavedPrompt.key(ask) && $0.spinOff == spinOff } }

    var body: some View {
        let node = store.node(nodeID)
        let titled = node?.title.trimmingCharacters(in: .whitespaces) ?? ""
        let name = titled.isEmpty ? "Untitled" : titled
        let working = JobQueue.shared.isLive(nodeID)
        let saved = self.saved
        let face = Appearance.shared.font
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("The AI does this with \u{201C}\(name)\u{201D}, what is on it and the items under it.")
                        .font(face.font(.caption)).foregroundStyle(Color.ink.opacity(0.55))
                        .fixedSize(horizontal: false, vertical: true)
                    field
                    // A design prompt: say what will be added to it, and what the AI here cannot do.
                    if AppSettings.shared.designGuidance, DesignBrief.isDesign([ask]) {
                        Label("Design prompt: design guidance will be added. The AI here cannot use Claude Design or make images; the result is the design written out, an SVG or HTML file, and a prompt to paste into Claude Design.", systemImage: "paintbrush.pointed")
                            .font(face.font(.caption)).foregroundStyle(Color.ink.opacity(0.55))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    destination
                    if working {
                        Label("The AI is already working on this item.", systemImage: "sparkles")
                            .font(face.font(.caption)).foregroundStyle(Color.ink.opacity(0.55))
                    }
                    if !saved.isEmpty {
                        section("SAVED")
                        ForEach(saved) { p in
                            row(p.text, spinOff: p.spinOff) { use(p.text, p.spinOff) } onDelete: { store.deletePrompt(p.id); store.save() }
                                .contextMenu {
                                    Button(role: .destructive) { store.deletePrompt(p.id); store.save() } label: { Label("Delete Prompt", systemImage: "trash") }
                                }
                        }
                    }
                    section("STARTERS")
                    ForEach(PromptBrief.starters) { p in
                        row(p.text, spinOff: p.spinOff) { use(p.text, p.spinOff) }
                    }
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.canvas)
            .navigationTitle("Apply a Prompt")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Run") { run() }.fontWeight(.semibold)
                        .disabled(ask.isEmpty || working || node == nil)
                        .keyboardShortcut(.return, modifiers: .command)
                        .help("Apply the prompt to the item (\u{2318}Return)")
                }
            }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        }
        .presentationDetents([.large])
        .onAppear { typing = true }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 560)
        #endif
    }

    /// The prompt itself, with the bookmark that keeps it for next time.
    private var field: some View {
        HStack(alignment: .top, spacing: 4) {
            TextField("What should the AI do with this item?", text: $text, axis: .vertical)
                .lineLimit(3...10)
                .textFieldStyle(.plain)
                .font(Appearance.shared.font.font(.body)).foregroundStyle(Color.ink).tint(Color.ink)
                .focused($typing)
                .accessibilityLabel("Prompt")
            Button { store.savePrompt(text: ask, spinOff: spinOff); store.save() } label: {
                Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.ink.opacity(ask.isEmpty ? 0.2 : isSaved ? 0.9 : 0.5))
                    .frame(width: 34, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(ask.isEmpty || isSaved)
            .help(isSaved ? "This prompt is saved" : "Save this prompt to use again")
            .accessibilityLabel(isSaved ? "Prompt saved" : "Save prompt")
        }
        .padding(.leading, 12).padding(.trailing, 4).padding(.vertical, 10)
        .background(PanelPalette.field, in: RoundedRectangle(cornerRadius: 14))
    }

    /// Where the result goes: onto the item, or spun off as items under it.
    private var destination: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: $spinOff.animation(.snappy(duration: 0.2))) {
                Label("Spin off as items", systemImage: PromptBrief.spinOffSymbol)
                    .font(Appearance.shared.font.font(.body)).foregroundStyle(Color.ink)
            }
            .tint(PanelPalette.orange)
            Text(spinOff
                 ? "Each part of what comes back becomes a new item under this one, with the part\u{2019}s text as its result."
                 : "What comes back is put on this item as its result. It can be spun off as items later, from the result.")
                .font(Appearance.shared.font.font(.caption)).foregroundStyle(Color.ink.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func section(_ title: String) -> some View {
        Text(title).font(PanelPalette.label(.caption)).foregroundStyle(Color.ink.opacity(0.55))
            .padding(.top, 6).accessibilityAddTraits(.isHeader)
    }

    /// One prompt to pick: its text, the spin-off glyph when its result is spun off, and (for a saved one) an x.
    private func row(_ prompt: String, spinOff: Bool, action: @escaping () -> Void, onDelete: (() -> Void)? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Button(action: action) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: spinOff ? PromptBrief.spinOffSymbol : PromptBrief.symbol)
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.ink.opacity(0.55))
                        .frame(width: 16)
                        .accessibilityLabel(spinOff ? "Spun off as items" : "Result on the item")
                    Text(prompt).font(Appearance.shared.font.font(.callout)).foregroundStyle(Color.ink)
                        .lineLimit(3).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(Color.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                .contentShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Puts this prompt in the field")
            if let onDelete {
                FieldIcon(systemImage: "xmark", width: ItemField.compact, action: onDelete)
                    .help("Delete this saved prompt").accessibilityLabel("Delete saved prompt")
            }
        }
    }

    private func use(_ prompt: String, _ spin: Bool) {
        text = prompt
        withAnimation(.snappy(duration: 0.2)) { spinOff = spin }
    }

    private func run() {
        guard !ask.isEmpty else { return }
        JobQueue.shared.applyPrompt(nodeID, prompt: ask, spinOff: spinOff)
        dismiss()
    }
}
