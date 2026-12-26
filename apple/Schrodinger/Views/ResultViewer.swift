import SwiftUI
import SwiftData
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// An item's AI result, filling the window. Its header is the result's name exactly as the attachment list has it, with
/// the same oval. Under it, the Markdown drawn as a document. Everything is edited where it is: tap the header or any
/// block of the text and type (there is no edit mode); what is typed is saved when the typing ends. Above, breadcrumbs
/// lead back to the items over this one. Below, a comment form sends the result back to the AI with the edits it needs.
struct ResultViewer: View {
    let nodeID: UUID
    var sel: Selection
    @Environment(\.modelContext) private var ctx
    @Environment(\.scenePhase) private var scenePhase
    private var store: Store { Store(ctx) }
    /// The edits the owner wants, as typed in the comment form.
    @State private var comment = ""
    @FocusState private var commenting: Bool
    /// What is being typed in now, and the text in its field. One thing at a time.
    @State private var editing: Editing? = nil
    @State private var draft = ""
    /// The `Editing.session` whose field has the keyboard.
    @FocusState private var writing: Int?
    @State private var sessions = 0
    /// Spin Off was tapped: the owner is asked before it is done. `spinCount`: how many items it would add.
    @State private var askSpin = false
    @State private var spinCount = 0

    /// The header, a block of the text (by its place), or a new block at the end.
    private struct Editing: Equatable {
        enum Part: Equatable { case title, block(Int, ResultText.Block), end }
        var part: Part
        /// Told apart from the field before it, so that one losing the keyboard does not end this one.
        var session: Int
        /// A heading's marks, kept out of the field, and what the field held at first.
        var marks = ""
        var before = ""
    }

    var body: some View {
        let node = store.node(nodeID)
        let text = node?.artifact ?? ""
        VStack(spacing: 0) {
            bar(node, text: text)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    if let node {
                        header(node, woven: WeaveLinks.isWoven(text))
                        page(text, locked: working(node))
                    }
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, 20).padding(.vertical, 18)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            if let node, !text.isEmpty, editing == nil { commentForm(node) }
        }
        .onChange(of: writing) { old, now in
            if let e = editing, old == e.session, now != e.session { finish() }
        }
        .onChange(of: scenePhase) { _, p in if p == .background { finish() } }
        .onDisappear { finish() }
        .background(Color.canvas.ignoresSafeArea())
        .accessibilityAddTraits(.isModal)
        .onAppear { Self.endEditing(); if text.isEmpty { close() } }
        .confirmationDialog(spinTitle, isPresented: $askSpin, titleVisibility: .visible) {
            if let node, spinCount > 0 {
                Button(spinCount == 1 ? "Add 1 Item" : "Add \(spinCount) Items") { spinOff(node) }
            }
            Button(spinCount == 0 ? "OK" : "Cancel", role: .cancel) {}
        } message: {
            Text(spinCount == 0
                 ? "Every part of this result is already an item under it."
                 : "Each part of the result becomes a new item under this one, with the part\u{2019}s text as its result. The result stays here too.")
        }
    }

    /// The AI is working on the item: its text is about to be replaced, so it is not typed in.
    private func working(_ node: Node) -> Bool { JobQueue.shared.latest(for: node.id)?.live ?? false }

    // MARK: The page

    /// The result's name, as in the attachment list: the oval and the item's text. Typing here renames the item.
    private func header(_ node: Node, woven: Bool) -> some View {
        let name = ResultText.name(for: node.title)
        let badge = ResultText.badge(name)
        let font = Appearance.shared.font.font(.largeTitle, weight: .bold)
        let typing = editing?.part == .title
        return VStack(alignment: .leading, spacing: 10) {
            ResultBadge(emoji: badge.emoji, woven: woven, height: 40)
                // The emoji is part of the title: tap the oval to type in all of it.
                .contentShape(Capsule())
                .onTapGesture { begin(.title, whole: true) }
            if typing, let e = editing {
                TextField("Untitled", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(font).foregroundStyle(Color.ink).tint(Color.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .focused($writing, equals: e.session)
                    // Return is OK, as in an item's text.
                    .onChange(of: draft) { _, v in
                        guard v.contains("\n") else { return }
                        draft = v.split(whereSeparator: \.isNewline).joined(separator: " ")
                        finish()
                    }
                    .onSubmit { finish() }
                    .accessibilityLabel("Title of the result")
            } else {
                Text(badge.rest)
                    .font(font).foregroundStyle(Color.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { begin(.title, at: $0) }
                    .accessibilityLabel(name)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityHint("Tap to edit the title")
                    .accessibilityAction { begin(.title) }
            }
        }
        .padding(.bottom, 8)
    }

    /// The text under the header, block by block, then a woven piece's list of threads (which the app writes).
    @ViewBuilder private func page(_ text: String, locked: Bool) -> some View {
        let body = WeaveLinks.withoutThreadList(text)
        ForEach(Array(ResultText.blocks(body).enumerated()), id: \.offset) { i, block in
            if let e = editing, case .block(i, _) = e.part {
                editor(e)
            } else {
                MarkdownView(blocks: Markdown.blocks(block.text, whole: body), selectable: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { p in if !locked { begin(.block(i, block), at: p) } }
                    .accessibilityHint(locked ? "" : "Tap to edit")
                    .accessibilityAction(named: "Edit") { if !locked { begin(.block(i, block)) } }
            }
        }
        if let e = editing, e.part == .end {
            editor(e)
        } else if !locked {
            // The space after the last block: tap it to write more.
            Color.clear.frame(height: 44).frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { begin(.end) }
                .accessibilityElement()
                .accessibilityLabel("Add text at the end")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { begin(.end) }
        }
        if let threads = WeaveLinks.threadListPart(of: text) { MarkdownView(blocks: Markdown.blocks(threads)) }
    }

    private func editor(_ e: Editing) -> some View {
        let level = e.marks.count - 1   // "## " is level 2; no marks, no heading
        return BlockEditor(text: $draft, font: e.marks.isEmpty ? Appearance.shared.font.font(.body) : MarkdownView.headingFont(level))
            .padding(.top, level > 0 ? MarkdownView.headingSpace(level) : 0)
            .focused($writing, equals: e.session)
            .accessibilityLabel("Text of the result")
    }

    // MARK: Typing

    /// Puts the cursor in one part of the page, where it was tapped (`point`, in that part) or else at its end. What
    /// was being typed elsewhere is saved first. `whole`: the title with the emoji it starts with, which is otherwise
    /// left in the oval.
    private func begin(_ part: Editing.Part, at point: CGPoint? = nil, whole: Bool = false) {
        guard let node = store.node(nodeID) else { return }
        var part = part
        let blocks = { ResultText.blocks(WeaveLinks.withoutThreadList(store.node(nodeID)?.artifact ?? "")) }
        if case .block(let i, _) = part {
            // Saving the block before can add or remove blocks above the one tapped, or move its lines.
            let was = blocks().count
            var edited: Int? = nil
            if case .block(let j, _)? = editing?.part { edited = j }
            finish()
            let now = blocks()
            let at = edited.map { $0 < i } == true ? i + now.count - was : i
            guard now.indices.contains(at) else { return }
            part = .block(at, now[at])
        } else { finish() }
        commenting = false
        sessions += 1
        var next = Editing(part: part, session: sessions)
        switch part {
        case .title:
            let badge = ResultText.badge(ResultText.name(for: node.title))
            if let emoji = badge.emoji, !whole { next.marks = emoji + " "; next.before = badge.rest } else { next.before = node.title }
        case .block(_, let b): (next.marks, next.before) = ResultText.marks(b.text)
        case .end: break
        }
        let ready = next
        draft = ready.before
        editing = ready
        let session = sessions
        // The tap, in the field's coordinates: a block's field has margins, and a heading has space above it.
        let caret = point.map { p -> CGPoint in
            if part == .title { return p }
            let level = ready.marks.count - 1
            return CGPoint(x: p.x + BlockEditor.inset.leading, y: p.y + BlockEditor.inset.top - (level > 0 ? MarkdownView.headingSpace(level) : 0))
        }
        Task { @MainActor in
            await Task.yield()
            writing = session
            // The field may not be on screen yet: ask again until it has the keyboard, then place the cursor.
            for _ in 0..<80 {
                try? await Task.sleep(for: .milliseconds(25))
                guard editing?.session == session, draft == ready.before else { return }
                if writing != session { writing = session; continue }
                guard let caret else { return }
                if Caret.place(at: caret) { return }
            }
        }
    }

    /// Ends the typing and saves it. Each change is recorded in the item's activity, so it can be undone.
    private func finish() {
        guard let e = editing else { return }
        editing = nil; writing = nil
        guard draft != e.before, let node = store.node(nodeID) else { return }
        let body = WeaveLinks.withoutThreadList(node.artifact ?? "")
        switch e.part {
        case .title:
            if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // An emoji typed at the start takes the place of the one in the oval.
                let own = ResultText.badge(ResultText.name(for: draft)).emoji != nil
                store.setTitle(typed: own ? draft : e.marks + draft, on: node)
            }
        case .block(let i, let block):
            let blank = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let typed = blank ? "" : e.marks + draft
            let now = ResultText.blocks(body)
            // The text was replaced meanwhile (another device, the AI): what was typed is kept, at the end.
            let same = now.indices.contains(i) && now[i] == block
            store.saveEditedResult(node, text: same ? ResultText.replacing(block, with: typed, in: body) : ResultText.appending(typed, to: body))
        case .end:
            store.saveEditedResult(node, text: ResultText.appending(draft, to: body))
        }
        store.save()
    }

    private var spinTitle: String {
        spinCount == 0 ? "Nothing to spin off" : spinCount == 1 ? "Spin off 1 item?" : "Spin off \(spinCount) items?"
    }
    /// Spin off: the result's parts become items under its item (see `PromptParts`), and the outline shows them.
    private func spinOff(_ node: Node) {
        guard let text = node.artifact, !text.isEmpty else { return }
        let made = store.spinOff(text, under: node)
        store.save()
        if !made.isEmpty { go(to: node.id) }
    }

    /// The comment form, under the result: what needs to change, and a button that sends the item back to the AI
    /// with it. The AI redoes the result; the comment is kept on the item. Not while the AI is already working on it.
    private func commentForm(_ node: Node) -> some View {
        let working = working(node)
        let empty = comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let fill = PanelPalette.orange
        return VStack(spacing: 0) {
            Divider()
            HStack(alignment: .bottom, spacing: 8) {
                TextField(working ? "The AI is working on this\u{2026}" : "Edits needed\u{2026}", text: $comment, axis: .vertical)
                    .lineLimit(1...5)
                    .textFieldStyle(.plain)
                    .font(Appearance.shared.font.font(.body)).foregroundStyle(Color.ink).tint(Color.ink)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(PanelPalette.field, in: RoundedRectangle(cornerRadius: 14))
                    .focused($commenting)
                    .disabled(working)
                    .accessibilityLabel("Edits needed")
                Button { sendEdits(node) } label: {
                    Image(systemName: NodeRow.sendToAISymbol).font(.system(size: 15, weight: .bold))
                        .foregroundStyle(PanelPalette.text(on: fill))
                        .frame(width: 36, height: 36)
                        .background { Circle().fill(fill) }
                        .contentShape(Circle())
                        .opacity(empty || working ? 0.35 : 1)
                }
                .buttonStyle(.plain)
                .disabled(empty || working)
                .help("Send back to the AI with these edits").accessibilityLabel("Send edits to the AI")
            }
            .frame(maxWidth: 720)
            .padding(.horizontal, 20).padding(.vertical, 10)
            .frame(maxWidth: .infinity)
        }
        .background(Color.canvas)
    }

    /// Records the comment on the item and hands it back to the AI, then returns to the item in the outline, where
    /// the AI's progress shows.
    private func sendEdits(_ node: Node) {
        let note = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty else { return }
        let last = JobQueue.shared.latest(for: node.id)
        if last?.kind == .weave {
            // A woven piece: woven again with the comment. The item's status and holder stay as they are.
            store.noteOnWeave(node, note: note); store.save()
            JobQueue.shared.weave(node.id)
        } else if last?.kind == .prompt, let prompt = last?.prompt, !prompt.isEmpty {
            // A prompt's result: the same prompt is applied again with the comment. Status and holder stay too.
            store.noteOnWeave(node, note: note); store.save()
            JobQueue.shared.applyPrompt(node.id, prompt: prompt, spinOff: false)
        } else {
            store.requestEdits(node, note: note); store.save()
            JobQueue.shared.handOff([node.id])
        }
        comment = ""; commenting = false
        go(to: node.id)
    }

    private func close() { sel.resultID = nil }
    /// Back to the outline, at one item: the outline shows it and opens its field.
    private func go(to id: UUID) { finish(); sel.resultID = nil; sel.open(id) }
    /// A breadcrumb: back to the outline zoomed into that item.
    private func crumbTapped(_ id: UUID) { finish(); sel.resultID = nil; sel.goTo(id) }

    /// The items above this one, outermost first. The item itself is the header.
    private func path(_ node: Node?) -> [Node] {
        var path: [Node] = []
        var p = node?.parentID.flatMap { store.node($0) }
        while let x = p, path.count < 64 { path.insert(x, at: 0); p = x.parentID.flatMap { store.node($0) } }
        return path
    }

    private func bar(_ node: Node?, text: String) -> some View {
        let crumbs = path(node)
        return HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    // The items above this one, by name. Each leads to its place in the outline.
                    ForEach(Array(crumbs.enumerated()), id: \.element.id) { i, n in
                        let name = n.title.isEmpty ? "Untitled" : n.title
                        crumb(name.uppercased(), systemImage: i == 0 ? "chevron.left" : nil, fill: [PanelPalette.lavender, PanelPalette.periwinkle, PanelPalette.rose][i % 3]) { crumbTapped(n.id) }
                            .accessibilityLabel("Back to \(name)")
                    }
                    // Where you are: not a button.
                    crumbLabel("RESULT", systemImage: nil, fill: PanelPalette.peach).accessibilityAddTraits(.isHeader)
                }
            }
            .defaultScrollAnchor(.trailing)
            if editing != nil {
                Button { finish() } label: {
                    Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(Color.ink)
                        .frame(width: 34, height: 34).contentShape(Rectangle())
                }
                .keyboardShortcut(.cancelAction)
                .help("Done typing (Esc)").accessibilityLabel("Done typing")
            } else {
                if !text.isEmpty {
                    Button { if let node { spinCount = store.spinOffCount(text, under: node); askSpin = true } } label: {
                        Image(systemName: PromptBrief.spinOffSymbol).font(.system(size: 15, weight: .medium)).foregroundStyle(Color.ink.opacity(0.6))
                            .frame(width: 34, height: 34).contentShape(Rectangle())
                    }
                    .help("Spin off as items under this one").accessibilityLabel("Spin off as items")
                    .accessibilityHint("Makes each part of the result an item under this one")
                    ShareLink(item: ResultFile(title: node?.title ?? "", markdown: text), preview: SharePreview(ResultFile.filename(for: node?.title ?? ""))) {
                        Image(systemName: "square.and.arrow.up").font(.system(size: 15, weight: .medium)).foregroundStyle(Color.ink.opacity(0.6))
                            .frame(width: 34, height: 34).contentShape(Rectangle())
                    }
                    .help("Share or open in another app").accessibilityLabel("Share result")
                }
                Button { if let node { go(to: node.id) } else { close() } } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .medium)).foregroundStyle(Color.ink.opacity(0.6))
                        .frame(width: 34, height: 34).contentShape(Rectangle())
                }
                .keyboardShortcut(.cancelAction)
                .help("Close (Esc)").accessibilityLabel("Close result")
            }
        }
        .buttonStyle(.plain)
        .padding(.leading, StatusBar.margin).padding(.trailing, 8).padding(.vertical, 6)
        .background(Color.canvas)
    }

    private func crumb(_ title: String, systemImage: String? = nil, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) { crumbLabel(title, systemImage: systemImage, fill: fill) }
    }

    private func crumbLabel(_ title: String, systemImage: String?, fill: Color) -> some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage).font(.system(size: 10, weight: .heavy)) }
            Text(title).font(PanelPalette.label(.caption)).lineLimit(1).truncationMode(.tail)
        }
        .foregroundStyle(PanelPalette.text(on: fill))
        .padding(.horizontal, 8).frame(maxWidth: 180).frame(height: 28)
        .background(fill)
        .contentShape(Rectangle())
    }

    /// Ends any typing in the outline underneath (and puts the keyboard away).
    private static func endEditing() {
        #if os(iOS)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #else
        NSApp.keyWindow?.makeFirstResponder(nil)
        #endif
    }
}

/// Markdown blocks drawn as a document, in the app's font.
struct MarkdownView: View {
    let blocks: [MarkdownBlock]
    /// The text can be selected. Off where a tap on it starts typing.
    var selectable = true

    var body: some View {
        if selectable { document.textSelection(.enabled) } else { document }
    }
    private var document: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in row(block) }
        }
        .foregroundStyle(Color.ink)
    }
    /// The space above a heading, by its level.
    static func headingSpace(_ level: Int) -> CGFloat { level <= 2 ? 8 : 3 }
    /// The font of a heading, by its level.
    static func headingFont(_ level: Int) -> Font {
        Appearance.shared.font.font(level == 1 ? .title : level == 2 ? .title2 : level == 3 ? .title3 : .headline, weight: .bold)
    }


    @ViewBuilder private func row(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(Markdown.inline(text))
                .font(Self.headingFont(level))
                .padding(.top, Self.headingSpace(level))
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let text):
            Text(Markdown.inline(text))
        case .listItem(let depth, let marker, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                mark(marker).frame(minWidth: 18, alignment: .trailing)
                Text(Markdown.inline(text))
            }
            .padding(.leading, CGFloat(depth) * 20)
        case .quote(let text):
            Text(Markdown.inline(text)).foregroundStyle(Color.ink.opacity(0.7))
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Rectangle().fill(Color.ink.opacity(0.25)).frame(width: 3) }
        case .code(let text):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(text).font(.system(.callout, design: .monospaced)).padding(10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PanelPalette.field, in: RoundedRectangle(cornerRadius: 6))
        case .rule:
            Divider().padding(.vertical, 4)
        case .table(let header, let rows):
            ScrollView(.horizontal, showsIndicators: false) {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 7) {
                    GridRow {
                        ForEach(Array(header.enumerated()), id: \.offset) { _, cell in Text(Markdown.inline(cell)).fontWeight(.semibold) }
                    }
                    Divider()
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, cells in
                        GridRow {
                            ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in Text(Markdown.inline(cell)) }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func mark(_ marker: MarkdownBlock.Marker) -> some View {
        switch marker {
        case .bullet: Text("\u{2022}")
        case .number(let n): Text(n + ".").monospacedDigit()
        case .task(let done): Image(systemName: done ? "checkmark.square" : "square").accessibilityLabel(done ? "Done" : "Not done")
        }
    }
}
