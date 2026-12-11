import Foundation
import SwiftData

/// A text file the AI made, to go on an item with its other attachments.
struct AIFile: Equatable, Sendable {
    var name: String
    var content: String
}

/// An item the AI thinks can be deleted, and why. The AI never deletes: a flag is kept for the owner, who deletes
/// the item or keeps it (see `FlagBox`). Items are named by the short ids the model was shown.
struct DeleteFlag: Equatable, Sendable {
    var item: String
    var reason: String = ""
}

/// Files from the AI. With any hand-off or prompt, the AI can put text files on the item: a table as CSV, a page as
/// HTML, a calendar event as ICS, a long document. They are listed with the item's other files, opened, shared and
/// removed the same way.
/// - A hand-off to Claude hands them in as `files` in `submit_result` (`schema`).
/// - A prompt's reply is text: each file comes between a `<<<file: name` line and a `<<<end file` line (`extract`),
///   and is taken out of the result. This works with every model.
/// Pure functions; `Store.addAIFiles` puts the files on the item.
enum FileBrief {
    /// The most files one reply can add.
    static let limit = 8
    /// The largest file taken.
    static let maxBytes = 2_000_000

    /// What the model is told about files. `tool`: they are handed in through `submit_result` (a hand-off);
    /// otherwise in the reply's text (a prompt).
    static func rules(tool: Bool) -> [String] {
        var rules = [
            "You can put text files on the item, with its other attachments. Use a file for something the owner will keep, open in another app or send on: a table as CSV, a page as HTML, a calendar event as ICS, a long document as Markdown. Give each a name with its extension (.md, .txt, .csv, .html, .svg, .json, .ics and the like) and its whole content. Text only: you cannot make images, PDFs or Office files. Make a file only when it serves the work.",
        ]
        if tool {
            rules.append("Hand files in as \"files\" in submit_result. Do not repeat a file's content in result_markdown: say there, in a line, what each file is.")
        } else {
            rules.append("Put each file in your reply between two lines of its own: a line \"<<<file: name.ext\" before its content and a line \"<<<end file\" after it. The files are taken out of the reply and are not part of the result, so the result names each file in a line and does not repeat it.")
        }
        return rules
    }

    /// JSON Schema of `files` in the `submit_result` tool's input.
    static var schema: [String: Any] {
        func str(_ d: String) -> [String: Any] { ["type": "string", "description": d] }
        let file: [String: Any] = [
            "type": "object",
            "properties": [
                "name": str("The file's name, with its extension"),
                "content": str("The file's whole content, as text"),
            ],
            "required": ["name", "content"],
        ]
        return ["type": "array", "items": file, "description": "Text files to put on the item, with its other attachments. Only when a file serves the work."]
    }

    /// Reads files from JSON objects. A file with no content is dropped.
    static func parse(_ items: [[String: Any]]) -> [AIFile] {
        var out: [AIFile] = []
        for f in items.prefix(limit) {
            let content = f["content"] as? String ?? ""
            if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            out.append(AIFile(name: cleanName(f["name"] as? String ?? ""), content: content))
        }
        return out
    }

    /// Takes the files out of a reply: the text without them, and the files. A file cut off before its closing line
    /// is taken with what there is of it.
    static func extract(_ source: String) -> (text: String, files: [AIFile]) {
        let text = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let pattern = "(?m)^[ \\t]*<<<[ \\t]*file[ \\t]*:[ \\t]*([^\\n]*?)[ \\t]*(?:>>>)?[ \\t]*\\n([\\s\\S]*?)(?:\\n[ \\t]*<<<[ \\t]*end[ \\t]*(?:of[ \\t]+)?file[ \\t]*(?:>>>)?[ \\t]*$|\\z)"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return (source, []) }
        let ns = text as NSString
        let found = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
        if found.isEmpty { return (source, []) }
        var files: [AIFile] = []
        for m in found {
            let content = ns.substring(with: m.range(at: 2))
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("<<<") { continue }
            files.append(AIFile(name: cleanName(ns.substring(with: m.range(at: 1))), content: content))
        }
        var rest = text
        for m in found.reversed() { rest = (rest as NSString).replacingCharacters(in: m.range, with: "") }
        rest = rest.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
        return (rest.trimmingCharacters(in: .whitespacesAndNewlines), Array(files.prefix(limit)))
    }

    /// A file name as it is kept: the last part of a path, without quotes or backticks around it, 80 characters at
    /// most; "Untitled.md" when there is none.
    static func cleanName(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\"'` \t\n"))
        name = (name as NSString).lastPathComponent
        if name.isEmpty || name == "/" || name == "." { return "Untitled.md" }
        if name.count > 80 { name = String(name.suffix(80)) }
        return name
    }
}

/// Flags from the AI. With any hand-off or prompt, the AI can flag items for deletion: a duplicate, something
/// finished and no longer needed, something the work made obsolete. Nothing is deleted by the AI. Each flag is kept
/// (as a `Proposal` of type `delete`) and shown to the owner in the box at the bottom of the outline (`FlagBox`),
/// where the item is deleted or kept.
/// - A hand-off to Claude hands flags in as `delete_flags` in `submit_result` (`schema`).
/// - A prompt's reply is text: the flags come as a JSON array in a fenced block labelled `flags` (`extract`), which is
///   taken out of the result. This works with every model.
/// Pure functions; `Store.applyFlags` files the flags.
enum FlagBrief {
    /// The most flags one reply can raise.
    static let limit = 50
    /// The label of the fenced block that holds a prompt's flags.
    static let fence = "flags"

    /// Words that ask for a clean-up: then the model is shown the whole outline with ids, not only the item and what
    /// is under it.
    private static let verbs = [
        "delet(e|es|ed|ing|ion|ions)", "remov(e|es|ed|ing|al)", "prun(e|es|ed|ing)", "clean(s|ed|ing)? ?up", "tidy(ing)?( up)?", "tidied( up)?",
        "de-?dup(e|es|ed|ing|licate|licates|licated|licating)", "duplicates?", "obsolete", "outdated", "redundant", "get(ting)? rid of",
        "clear(s|ed|ing)? out", "cull(s|ed|ing)?", "weed(s|ed|ing)? out", "declutter(s|ed|ing)?", "no longer needed",
    ]

    /// The texts ask for items to be cleaned up.
    static func asked(_ texts: [String]) -> Bool {
        let text = texts.joined(separator: "\n").lowercased()
        return text.range(of: "\\b(" + verbs.joined(separator: "|") + ")\\b", options: .regularExpression) != nil
    }

    /// What the model is told about flagging. `tool`: the flags are handed in through `submit_result` (a hand-off);
    /// otherwise as a fenced block in the reply (a prompt).
    static func rules(tool: Bool) -> [String] {
        var rules = [
            "You can flag items for deletion: any item listed with an id in square brackets that is a duplicate of another, is finished and no longer needed, or is made obsolete by this work. You never delete anything yourself: the owner sees each flagged item with your reason, and deletes it or keeps it. Flagging an item flags everything under it. Flag only what clearly can go; most work flags nothing.",
        ]
        if tool {
            rules.append("Hand flags in as \"delete_flags\" in submit_result: each with \"item\" (the item's id, copied exactly, without the brackets) and \"reason\" (one short sentence for the owner).")
        } else {
            rules.append("Give flags as a JSON array in a fenced code block labelled \(fence) (a line of three backticks followed by \(fence), the array, a line of three backticks): each object with \"item\" (the item's id, copied exactly, without the brackets) and \"reason\" (one short sentence for the owner). The block is taken out of the reply and is not part of the result.")
        }
        return rules
    }

    /// JSON Schema of `delete_flags` in the `submit_result` tool's input.
    static var schema: [String: Any] {
        func str(_ d: String) -> [String: Any] { ["type": "string", "description": d] }
        let flag: [String: Any] = [
            "type": "object",
            "properties": [
                "item": str("Id of the item to flag"),
                "reason": str("Why it can be deleted, in one short sentence for the owner"),
            ],
            "required": ["item", "reason"],
        ]
        return ["type": "array", "items": flag, "description": "Items to flag for deletion. The owner decides; nothing is deleted by you. Only what clearly can go."]
    }

    /// Reads flags from JSON objects. A flag that does not name an item is dropped.
    static func parse(_ items: [[String: Any]]) -> [DeleteFlag] {
        var out: [DeleteFlag] = []
        for f in items.prefix(limit) {
            let raw = (f["item"] as? String) ?? (f["item_id"] as? String) ?? (f["id"] as? String) ?? ""
            let item = String(raw.uppercased().filter { $0.isHexDigit || $0 == "-" })
            if item.count < 8 { continue }
            let reason = (f["reason"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            out.append(DeleteFlag(item: item, reason: String(reason.prefix(300))))
        }
        return out
    }

    /// Takes the `flags` blocks out of a reply: the text without them, and the flags they hold. A block that was cut
    /// off before its closing fence, or does not hold JSON, is taken out all the same and gives no flags.
    static func extract(_ source: String) -> (text: String, flags: [DeleteFlag]) {
        let text = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let pattern = "(?m)^[ \\t]*(`{3,}|~{3,})[ \\t]*" + fence + "[ \\t]*\\n([\\s\\S]*?)(?:\\n[ \\t]*\\1[ \\t]*$|\\z)"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return (source, []) }
        let ns = text as NSString
        let found = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
        if found.isEmpty { return (source, []) }
        var flags: [DeleteFlag] = []
        for m in found {
            let inner = ns.substring(with: m.range(at: 2))
            guard let data = inner.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) else { continue }
            if let list = json as? [[String: Any]] {
                flags += parse(list)
            } else if let object = json as? [String: Any], let list = object[fence] as? [[String: Any]] {
                flags += parse(list)
            }
        }
        var rest = text
        for m in found.reversed() { rest = (rest as NSString).replacingCharacters(in: m.range, with: "") }
        rest = rest.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
        return (rest.trimmingCharacters(in: .whitespacesAndNewlines), Array(flags.prefix(limit)))
    }

    /// The rules for files and for flags, as a block to put after a system prompt.
    static func block(tool: Bool) -> String {
        "Files and flags:\n" + (FileBrief.rules(tool: tool) + rules(tool: tool)).map { "- " + $0 }.joined(separator: "\n")
    }
}

extension Store {
    /// Puts the AI's files on an item, as file attachments. A file the item already has (same name, same content)
    /// is not added twice. Returns how many were added.
    @discardableResult
    func addAIFiles(_ files: [AIFile], to n: Node) -> Int {
        if files.isEmpty { return 0 }
        var have: [String: [Data]] = [:]
        for a in attachments(for: n.id) where a.kind == .file {
            if let d = a.data { have[a.urlString, default: []].append(d) }
        }
        var added = 0
        for f in files.prefix(FileBrief.limit) {
            let name = FileBrief.cleanName(f.name)
            guard let data = f.content.data(using: .utf8), !data.isEmpty, data.count <= FileBrief.maxBytes else { continue }
            if (have[name] ?? []).contains(data) { continue }
            have[name, default: []].append(data)
            addFile(name: name, data: data, to: n.id)
            added += 1
        }
        if added > 0 { n.updatedAt = Date() }
        return added
    }

    // MARK: - Items flagged for deletion (by the AI, for the owner to delete or keep)

    /// The open flags, newest first. A flag whose item has since been deleted is not among them.
    func deletionFlags() -> [Proposal] {
        inbox().filter { p in
            guard p.type == .delete, let id = p.nodeID, let n = node(id) else { return false }
            return !n.isDeleted
        }
    }

    /// Flags an item for deletion, with the AI's reason. Returns nil (and files nothing) when the item is flagged
    /// already.
    @discardableResult
    func flagForDeletion(_ n: Node, reason: String) -> Proposal? {
        let id = n.id
        if inbox().contains(where: { $0.type == .delete && $0.nodeID == id }) { return nil }
        let p = Proposal(projectID: project(of: n).id, nodeID: id, type: .delete, summary: reason, payload: [:])
        ctx.insert(p)
        return p
    }

    /// Files the flags the AI handed in. An item is named by the start of its id; a name that fits no item, or more
    /// than one, is skipped. Nothing is deleted. Returns how many items were newly flagged.
    @discardableResult
    func applyFlags(_ flags: [DeleteFlag]) -> Int {
        if flags.isEmpty { return 0 }
        let all = allNodes().filter { !$0.isDeleted }
        var flagged = 0
        for f in flags.prefix(FlagBrief.limit) {
            let key = f.item.uppercased()
            if key.count < 8 { continue }
            let hits = all.filter { $0.id.uuidString.hasPrefix(key) }
            if hits.count != 1 { continue }
            if flagForDeletion(hits[0], reason: f.reason) != nil { flagged += 1 }
        }
        return flagged
    }

    /// The owner deletes a flagged item: the item and everything under it go (History keeps them, and they can be
    /// brought back from there), and the flag is closed, with the flags of the items that went with it.
    func deleteFlagged(_ p: Proposal) {
        guard p.type == .delete, p.status == .open else { return }
        if let id = p.nodeID, let n = node(id), !n.isDeleted {
            let gone = Set([id] + descendants(of: id).map(\.id))
            for other in inbox() where other.type == .delete && other.id != p.id {
                if let o = other.nodeID, gone.contains(o) { other.status = .accepted }
            }
            delete(n, actor: .human)
        }
        p.status = .accepted
    }

    /// The owner keeps a flagged item: the flag is closed and the item is left as it is.
    func keepFlagged(_ p: Proposal) {
        guard p.type == .delete, p.status == .open else { return }
        p.status = .dismissed
    }
}
