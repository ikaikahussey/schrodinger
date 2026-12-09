import Foundation

/// A result's text, cut into the parts that become items under its item when it is spun off. Each part is a title
/// (the new item's text) and a body (the new item's result; may be empty).
///
/// How a text is cut, first rule that gives parts:
/// 1. By headings: the shallowest heading level used at least twice. A section is a part; its heading is the title.
///    Text before the first of them is a part of its own (a lone title heading above it is not).
/// 2. By list: two or more top-level list items. Each is a part; what is nested under it is its body. A bold lead
///    (`**Name**: detail`) gives the title and the rest is body.
/// 3. By paragraph: two or more paragraphs, one part each.
/// 4. The whole text as one part.
/// Fenced code is never cut. Pure functions: no store here.
enum PromptParts {
    struct Part: Equatable, Sendable {
        var title: String
        var body: String = ""
    }

    /// The most items one result is spun off into.
    static let limit = 40
    /// The longest title a part is given. A longer first line is cut here and kept whole in the body.
    static let titleLength = 90

    static func split(_ source: String) -> [Part] {
        let text = unfenced(source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
        guard !text.isEmpty else { return [] }
        let lines = text.components(separatedBy: "\n")
        let code = fenced(lines)
        var parts = byHeadings(lines, code)
        if parts.isEmpty { parts = byList(lines, code) }
        if parts.isEmpty { parts = byParagraphs(lines, code) }
        if parts.isEmpty, let one = part(from: text) { parts = [one] }
        return Array(parts.prefix(limit))
    }

    /// The text without a code fence around the whole of it (models sometimes wrap a Markdown reply in one).
    static func unfenced(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("```"), t.hasSuffix("```"), t.count > 6, let firstBreak = t.firstIndex(of: "\n") else { return t }
        let inner = t[t.index(after: firstBreak)...].dropLast(3)
        return inner.contains("```") ? t : inner.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// For each line: it is a code fence or inside one.
    static func fenced(_ lines: [String]) -> [Bool] {
        var out: [Bool] = []
        var open: String? = nil
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let mark = open {
                out.append(true)
                if line.hasPrefix(mark) { open = nil }
            } else if line.hasPrefix("```") || line.hasPrefix("~~~") {
                out.append(true)
                open = String(line.prefix(3))
            } else {
                out.append(false)
            }
        }
        return out
    }

    /// A heading line (`## Text`): its level and text. A `#tag` (no space) is not a heading.
    static func heading(_ raw: String) -> (level: Int, text: String)? {
        let line = raw.trimmingCharacters(in: .whitespaces)
        let level = line.prefix { $0 == "#" }.count
        guard (1...6).contains(level) else { return nil }
        let rest = line.dropFirst(level)
        guard rest.first == " " || rest.first == "\t" else { return nil }
        var text = rest.trimmingCharacters(in: .whitespaces)
        while text.hasSuffix("#") { text.removeLast() }   // a closing run of #
        return (level, text.trimmingCharacters(in: .whitespaces))
    }

    /// A list item's line: how far it is indented and its text without the marker and any check box.
    static func listItem(_ raw: String) -> (indent: Int, text: String)? {
        let indent = self.indent(of: raw)
        let line = raw.trimmingCharacters(in: .whitespaces)
        var text: Substring
        if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
            text = line.dropFirst(2)
        } else {
            let digits = line.prefix { $0.isASCII && $0.isNumber }
            let rest = line.dropFirst(digits.count)
            guard !digits.isEmpty, digits.count <= 3, rest.first == "." || rest.first == ")", rest.dropFirst().first == " " else { return nil }
            text = rest.dropFirst(2)
        }
        var t = text.trimmingCharacters(in: .whitespaces)
        for box in ["[ ] ", "[x] ", "[X] "] where t.hasPrefix(box) { t = String(t.dropFirst(box.count)).trimmingCharacters(in: .whitespaces) }
        return t.isEmpty ? nil : (indent, t)
    }

    static func indent(of raw: String) -> Int {
        var n = 0
        for ch in raw {
            if ch == " " { n += 1 } else if ch == "\t" { n += 4 } else { break }
        }
        return n
    }

    // MARK: The rules

    private static func byHeadings(_ lines: [String], _ code: [Bool]) -> [Part] {
        var counts: [Int: Int] = [:]
        for (i, raw) in lines.enumerated() where !code[i] {
            if let h = heading(raw) { counts[h.level, default: 0] += 1 }
        }
        guard let level = counts.filter({ $0.value >= 2 }).keys.min() else { return [] }
        var parts: [Part] = []
        var lead: [String] = []
        var title: String? = nil
        var body: [String] = []
        func close() {
            guard let t = title else { return }
            let text = body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            let name = unnumbered(plain(t))
            if !name.isEmpty { parts.append(Part(title: clip(name, titleLength), body: text)) }
            else if let p = part(from: text) { parts.append(p) }
        }
        for (i, raw) in lines.enumerated() {
            if !code[i], let h = heading(raw), h.level <= level {
                // A heading above the parts' level (the title of the whole) ends a part and starts none.
                close(); title = nil; body = []
                if h.level == level { title = h.text }
                continue
            }
            if title == nil { lead.append(raw) } else { body.append(raw) }
        }
        close()
        let before = lead.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if let p = part(from: before) { parts.insert(p, at: 0) }
        return parts
    }

    private static func byList(_ lines: [String], _ code: [Bool]) -> [Part] {
        var least: Int? = nil
        for (i, raw) in lines.enumerated() where !code[i] {
            if let item = listItem(raw) { least = min(least ?? item.indent, item.indent) }
        }
        guard let top = least else { return [] }
        func isTop(_ i: Int) -> (indent: Int, text: String)? {
            guard !code[i], let item = listItem(lines[i]), item.indent <= top + 1 else { return nil }
            return item
        }
        guard lines.indices.filter({ isTop($0) != nil }).count >= 2 else { return [] }
        var parts: [Part] = []
        var first: String? = nil
        var under: [String] = []
        var blankBefore = false
        func close() {
            guard let f = first else { return }
            parts.append(listPart(first: f, under: under))
        }
        for (i, raw) in lines.enumerated() {
            let blank = raw.trimmingCharacters(in: .whitespaces).isEmpty
            if let item = isTop(i) {
                close(); first = item.text; under = []
            } else if first != nil {
                // A paragraph at the margin after a blank line is not part of the item above it.
                if !blank, blankBefore, !code[i], indent(of: raw) <= top { close(); first = nil; under = [] }
                else { under.append(raw) }
            }
            blankBefore = blank
        }
        close()
        return parts
    }

    private static func listPart(first: String, under: [String]) -> Part {
        var title = first
        var rest = ""
        if let (name, after) = boldLead(first) { title = name; rest = after }
        title = plain(title)
        let widths = under.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map { indent(of: $0) }
        let cut = widths.min() ?? 0
        let nested = under.map { dedent($0, by: cut) }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        var body = [rest, nested].filter { !$0.isEmpty }.joined(separator: "\n\n")
        if title.count > titleLength {
            body = [plain(first), nested].filter { !$0.isEmpty }.joined(separator: "\n\n")
            title = clip(title, titleLength)
        }
        return Part(title: title, body: body)
    }

    private static func byParagraphs(_ lines: [String], _ code: [Bool]) -> [Part] {
        var chunks: [String] = []
        var cur: [String] = []
        for (i, raw) in lines.enumerated() {
            if !code[i], raw.trimmingCharacters(in: .whitespaces).isEmpty {
                if !cur.isEmpty { chunks.append(cur.joined(separator: "\n")); cur = [] }
            } else {
                cur.append(raw)
            }
        }
        if !cur.isEmpty { chunks.append(cur.joined(separator: "\n")) }
        guard chunks.count >= 2 else { return [] }
        return chunks.compactMap { part(from: $0) }
    }

    /// One part from a run of text: its first line is the title. Text of one short line is a title alone.
    static func part(from text: String) -> Part? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let rows = t.components(separatedBy: "\n")
        var head = rows[0]
        if let h = heading(head) { head = h.text } else if let item = listItem(head) { head = item.text }
        if rows.count >= 2, let name = boldLead(head), name.rest.isEmpty {
            // A bold line of its own, then text: a title and its body.
            let below = rows.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return Part(title: clip(plain(name.name), titleLength), body: below)
        }
        let name = plain(head)
        guard !name.isEmpty else { return Part(title: "Untitled", body: t) }
        if rows.count == 1, name.count <= titleLength { return Part(title: name) }
        return Part(title: clip(name, titleLength), body: t)
    }

    // MARK: Text

    /// `**Name**: detail` (or with a dash, or nothing after): the name and the detail.
    static func boldLead(_ text: String) -> (name: String, rest: String)? {
        guard let re = try? NSRegularExpression(pattern: "^\\*\\*(.+?)\\*\\*\\s*[:\\u2014\\u2013.-]?\\s*(.*)$") else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let name = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
        var cleaned = name
        while cleaned.hasSuffix(":") || cleaned.hasSuffix(".") { cleaned.removeLast() }
        guard !cleaned.isEmpty else { return nil }
        return (cleaned, ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces))
    }

    /// A line as plain text: links keep their words, and bold, italic-underscore and code marks are removed.
    static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "!?\\[([^\\]]*)\\]\\([^)]*\\)", with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// Without a leading number ("3. Name", "3) Name"): the outline numbers its own items.
    static func unnumbered(_ text: String) -> String {
        text.replacingOccurrences(of: "^\\d{1,3}[.)]\\s+", with: "", options: .regularExpression)
    }

    /// At most `length` characters, cut at a space where there is one, with an ellipsis when cut.
    static func clip(_ text: String, _ length: Int) -> String {
        guard text.count > length else { return text }
        var cut = String(text.prefix(length))
        if let space = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: space) > length / 2 { cut = String(cut[..<space]) }
        return cut.trimmingCharacters(in: .whitespaces) + "\u{2026}"
    }

    private static func dedent(_ raw: String, by n: Int) -> String {
        var left = n
        var s = Substring(raw)
        while left > 0, let ch = s.first, ch == " " || ch == "\t" { left -= ch == "\t" ? 4 : 1; s = s.dropFirst() }
        return String(s)
    }
}
