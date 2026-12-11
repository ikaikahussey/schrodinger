import Foundation
import SwiftData

/// Applying a prompt to an item: the owner types what the AI should do with the item (or picks a prompt saved
/// earlier), and the AI does it with the item, what is on it and the items under it as its material. It happens only
/// when the owner asks (the prompt button in the item's field). What comes back goes one of two ways, chosen with the
/// prompt:
/// - onto the item as its result, read, edited, shared and commented on like any result; or
/// - spun off: cut into parts (`PromptParts`), each a new item under the item, with the part's text as its result.
/// A result already on an item can be spun off later too, from the result viewer. The item's status and holder are
/// not changed either way. A prompt that asks for items to be moved has them moved (see `MoveBrief`); when that is
/// all it asks, nothing is put on the item.
@MainActor
enum PromptBrief {
    /// The glyph for applying a prompt.
    static let symbol = "text.bubble"
    /// The glyph for spinning a result off into items: one line parting into several (Weave's glyph, the other way).
    static let spinOffSymbol = "arrow.triangle.branch"
    /// Characters of the result now on the item that go to the model.
    static let resultLength = 20_000

    /// A prompt offered before the owner has saved any of their own.
    struct Starter: Identifiable, Sendable {
        let text: String
        let spinOff: Bool
        var id: String { text }
    }
    static let starters: [Starter] = [
        Starter(text: "Break this into the steps it takes, in order.", spinOff: true),
        Starter(text: "List the open questions that have to be answered before this can be done.", spinOff: true),
        Starter(text: "Write a first draft of this.", spinOff: false),
        Starter(text: "Give three different ways to approach this, with the case for each.", spinOff: true),
        Starter(text: "Find the weak points in this and say how to fix each one.", spinOff: false),
        Starter(text: "Summarize this and everything under it in one paragraph.", spinOff: false),
    ]

    /// `web`: the model can search the web and fetch pages in this request (Claude). Claude is also sent the item's
    /// photos and files; another model gets their text from the caller (`AttachmentPayload.appendix`).
    static func make(nodeID: UUID, prompt: String, spinOff: Bool, web: Bool, container: ModelContainer, budget: Int = 120_000) -> HandoffBrief.Text? {
        let s = Store(container.mainContext)
        let ask = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let item = s.node(nodeID), !item.isDeleted, !ask.isEmpty else { return nil }
        // A prompt that asks for a design gets the design rules after the system prompt (the owner's words stay as typed).
        var rules = DesignBrief.edited(system: system(project: s.project(of: item), spinOff: spinOff, web: web),
                                        texts: [ask], spinOff: spinOff, enabled: AppSettings.shared.designGuidance)
        // A prompt that asks for items to be moved gets the rules for moving and the outline with ids (see MoveBrief).
        let moving = MoveBrief.asked([ask])
        if moving { rules += "\n\n" + MoveBrief.block(tool: false) }
        // Any prompt can have files put on the item and items flagged for deletion (see FileBrief, FlagBrief). A
        // model that reads little (on device) is not told: the rules would crowd out the material.
        if budget >= 20_000 { rules += "\n\n" + FlagBrief.block(tool: false) }
        let whole = moving || FlagBrief.asked([ask])
        let outline = whole ? MoveBrief.section(store: s, focus: item.id, budget: min(16_000, max(1_500, budget / 3))) : nil
        let parts = AttachmentPayload.parts(s.payloadFiles(of: item.id))
        return HandoffBrief.Text(system: rules,
                                 prompt: self.prompt(item: item, ask: ask, store: s, budget: budget, attached: web ? AttachmentPayload.note(parts) : nil, outline: outline),
                                 attachments: parts, moves: moving)
    }

    static func system(project: Node, spinOff: Bool, web: Bool) -> String {
        var rules = [
            "Do exactly what the prompt asks, with the item as its subject. The item's title, notes, result, links, photos and files and the items under it are your material.",
            "State nothing about the owner's own affairs that the material does not say." + (web ? " You can search the web and fetch pages for outside facts you are not sure of; give the sources as links." : ""),
            "You cannot send, post, buy, book, call or contact anyone, and nothing you write leaves the app. Where the prompt needs one of those, prepare everything for the owner to do it.",
            "Return only the result, in Markdown. No preamble, no closing remarks, no notes about what you did.",
        ]
        if spinOff {
            rules.append("The result will be cut into separate items, added under the item. Write it as parts. Begin every part with a line that starts with \"## \" followed by a short title for the part: the title becomes the new item's text, so write it as an outline item (no numbering, no trailing punctuation). Under the heading, write the part's content; a part that needs no content is its heading alone. Write nothing before the first heading and nothing after the last part. Use \"## \" for no other purpose. Make as many parts as the prompt calls for, \(PromptParts.limit) at most, and do not repeat an item that is already under the item.")
        }
        return """
        You apply a prompt the owner wrote to one item of their outline. Do it now, in this one turn: there is no later turn and no one to ask.
        Context, from the top of the outline: "\(project.title)"\(project.goal.isEmpty ? "" : "\nIts goal: " + project.goal)\(project.constraints.isEmpty ? "" : "\nConstraints: " + project.constraints)

        \(rules.map { "- " + $0 }.joined(separator: "\n"))
        """
    }

    /// `attached`: what is said about the item's photos and files (see `AttachmentPayload.note`).
    /// `outline`: the whole outline with ids, when the prompt asks for items to be moved (see `MoveBrief.section`).
    static func prompt(item: Node, ask: String, store s: Store, budget: Int = 120_000, now: Date = Date(), attached: String? = nil, outline: String? = nil) -> String {
        var lines = ["Today is \(now.dayString)."]
        lines.append("The item: \"\(item.title)\"")
        lines.append("The item's id: \(WeaveLinks.ref(item.id))")
        var path: [String] = []
        var cur = item
        while let pid = cur.parentID, let up = s.node(pid), path.count < 12 { path.insert(up.title, at: 0); cur = up }
        if !path.isEmpty { lines.append("Where it sits in the outline: " + path.joined(separator: " > ")) }
        // A top-level item's notes are kept as its goal.
        let notes = (item.isProject ? item.goal : item.notes).trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty { lines.append("Notes on the item:\n\(notes)") }
        if let d = item.due { lines.append("Its date: \(d.dayString)") }
        let links = s.attachments(for: item.id).filter { $0.kind == .link }.map(\.urlString)
        if !links.isEmpty { lines.append("Links on the item:\n" + links.map { "- \($0)" }.joined(separator: "\n")) }
        if let a = item.artifact?.trimmingCharacters(in: .whitespacesAndNewlines), !a.isEmpty {
            lines.append("The result now on the item:\n\(WeaveLinks.withoutThreadList(a).prefix(resultLength))")
        }
        let under = WeaveBrief.material(root: item, store: s, budget: budget)
        if under.count > 0 {
            lines.append("The items under it. Each begins with a line: number, [id], title. Deeper numbers are under shallower ones.\n\n\(under.text)")
        }
        if !item.acceptanceNote.isEmpty { lines.append("The owner's comments on the earlier result (address these):\n\(item.acceptanceNote)") }
        if let attached, !attached.isEmpty { lines.append(attached) }
        if let outline, !outline.isEmpty { lines.append(outline) }
        lines.append("The owner's prompt (do this):\n\(ask)")
        return lines.joined(separator: "\n\n")
    }
}

extension Store {
    /// Puts a prompt's result on its item as the item's result. Recorded in the item's activity with the prompt, so
    /// the text that was there before can be brought back with undo. The item's status and holder stay as they are.
    /// Returns the result as stored (nil when the model returned nothing).
    @discardableResult
    func applyPromptResult(_ text: String, to n: Node, prompt: String) -> String? {
        let body = PromptParts.unfenced(text)
        guard !body.isEmpty else { return nil }
        update(n, actor: .ai, detail: "prompt applied: \(PromptParts.clip(PromptParts.plain(prompt), 80))") { $0.artifact = body }
        return body
    }

    /// Spins a result's text off into items under `n`: one new item for each part (see `PromptParts`), in order,
    /// after the items already there. A part's title is the item's text and its body the item's result. A part whose
    /// title is already an item under `n` is left out, so spinning the same result off twice adds nothing twice.
    /// The item's own result, status and holder are not changed. Each new item is recorded in History as added.
    @discardableResult
    func spinOff(_ text: String, under n: Node, actor: Actor = .human) -> [Node] {
        var have = Set(children(of: n.id).map { Self.normalized($0.title) })
        var made: [Node] = []
        for part in PromptParts.split(WeaveLinks.withoutThreadList(text)) {
            let key = Self.normalized(part.title)
            if key.isEmpty || have.contains(key) { continue }
            have.insert(key)
            let child = create(title: part.title, parentID: n.id, actor: actor)
            if !part.body.isEmpty { child.artifact = part.body }
            made.append(child)
        }
        if !made.isEmpty { n.collapsed = false }
        return made
    }

    /// How many items spinning this text off under `n` would add now.
    func spinOffCount(_ text: String, under n: Node) -> Int {
        var have = Set(children(of: n.id).map { Self.normalized($0.title) })
        var count = 0
        for part in PromptParts.split(WeaveLinks.withoutThreadList(text)) {
            let key = Self.normalized(part.title)
            if key.isEmpty || have.contains(key) { continue }
            have.insert(key)
            count += 1
        }
        return count
    }
}
