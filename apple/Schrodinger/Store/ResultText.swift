import Foundation

/// A result's text as its page shows it: a header, which is the name the result has in its item's attachment list, and
/// the text under it, cut into blocks that are each edited in place. Pure functions: no store and no views here.
enum ResultText {
    // MARK: The name

    /// What a result is called, in the attachment list and at the top of its page alike: its item's text, on one line.
    static func name(for title: String) -> String {
        let t = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return t.isEmpty ? "Result" : t
    }

    /// The name with an emoji at its start taken off, for the oval beside it. No emoji when the name is only that.
    static func badge(_ name: String) -> (emoji: String?, rest: String) {
        guard let first = name.first, isEmoji(first) else { return (nil, name) }
        let rest = name.dropFirst().trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? (nil, name) : (String(first), rest)
    }
    private static func isEmoji(_ c: Character) -> Bool {
        guard let s = c.unicodeScalars.first else { return false }
        // A digit or # counts as an emoji scalar; only one that is drawn as a picture is meant.
        return s.properties.isEmojiPresentation || (s.properties.isEmoji && c.unicodeScalars.contains { $0.value == 0xFE0F })
    }

    // MARK: The title heading in the text

    /// How many lines at the start are the text's own title (`# Title` and the blank lines around it). 0 with no such
    /// line, or with several headings of that level, which are then sections and not a title.
    static func titleLines(_ lines: [String]) -> Int {
        guard let i = lines.firstIndex(where: { !isBlank($0) }), PromptParts.heading(lines[i])?.level == 1 else { return 0 }
        let code = PromptParts.fenced(lines)
        guard !lines.indices.contains(where: { $0 > i && !code[$0] && PromptParts.heading(lines[$0])?.level == 1 }) else { return 0 }
        var end = i + 1
        while end < lines.count, isBlank(lines[end]) { end += 1 }
        return end
    }

    /// The text under a heading that is the result's name: what is shared, copied and opened in other apps.
    static func titled(_ text: String, title: String) -> String {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return text }
        let lines = self.lines(text)
        let body = lines.dropFirst(titleLines(lines)).joined(separator: "\n")
        let head = "# " + name(for: title)
        return body.isEmpty ? head : head + "\n\n" + body
    }

    // MARK: Blocks

    /// One stretch of the text that is edited by itself: a heading, a paragraph, a list, a table, a code block.
    struct Block: Equatable, Sendable {
        /// The lines it takes up in the text.
        var range: Range<Int>
        var text: String
    }

    /// The text's blocks, in order, without its title heading.
    static func blocks(_ text: String) -> [Block] {
        let lines = self.lines(text)
        let start = titleLines(lines)
        guard lines[start...].contains(where: { !isBlank($0) }) else { return [] }
        // These tags can hold blank lines; text with them is one block.
        if text.range(of: "<(pre|script|style)\\b|<!--", options: [.regularExpression, .caseInsensitive]) != nil {
            return [Block(range: start..<lines.count, text: lines[start...].joined(separator: "\n"))]
        }
        let code = PromptParts.fenced(lines)
        var ranges: [Range<Int>] = []
        var from: Int? = nil
        func close(_ end: Int) { if let f = from { ranges.append(f..<end) }; from = nil }
        var fence: String? = nil
        for i in start..<lines.count {
            let line = lines[i].trimmingCharacters(in: .whitespaces)
            if code[i] {
                if let mark = fence {
                    if line.hasPrefix(mark) { fence = nil; close(i + 1) }
                } else {
                    close(i); from = i; fence = String(line.prefix(3))
                }
            } else if line.isEmpty {
                close(i)
            } else if PromptParts.heading(line) != nil {
                close(i); ranges.append(i..<(i + 1))
            } else if from == nil {
                // An indented line after a blank one goes on with the list above it.
                if let last = ranges.last, PromptParts.indent(of: lines[i]) > 0, !code[last.lowerBound], PromptParts.listItem(lines[last.lowerBound]) != nil {
                    ranges.removeLast(); from = last.lowerBound
                } else { from = i }
            }
        }
        close(lines.count)
        return ranges.map { Block(range: $0, text: lines[$0].joined(separator: "\n")) }
    }

    /// The text with one block retyped. Nothing typed removes the block. Every other line stays as it was.
    static func replacing(_ block: Block, with typed: String, in text: String) -> String {
        var lines = self.lines(text)
        guard block.range.upperBound <= lines.count else { return text }
        let new = typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [""] : self.lines(typed)
        lines.replaceSubrange(block.range, with: new)
        return lines.joined(separator: "\n")
    }

    /// The text with a new block at its end.
    static func appending(_ typed: String, to text: String) -> String {
        let new = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty else { return text }
        let old = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return old.isEmpty ? new : old + "\n\n" + new
    }

    /// A heading block's marks ("## ") and its words, so that only the words are typed. No marks for any other block.
    static func marks(_ block: String) -> (marks: String, words: String) {
        guard !block.contains("\n"), let h = PromptParts.heading(block) else { return ("", block) }
        return (String(repeating: "#", count: h.level) + " ", h.text)
    }

    private static func lines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
    }
    private static func isBlank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespaces).isEmpty }
}
