import Foundation
import SwiftUI

/// The links the app makes for the tags in an item's text. `schrodinger://tag/errand` leads to the collection page of
/// #errand, `schrodinger://tag/@keoni` to the person. Nothing is stored: a tag has a page as soon as it is typed.
enum TagLink {
    private static let host = "tag"
    /// What a tag is made of (see `Tags`), and the `@` of a person tag. Everything else is escaped.
    private static let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789_-@")

    /// `tag` as it is kept in a set of tags: "errand", "@keoni".
    static func url(_ tag: String) -> URL? {
        tag.addingPercentEncoding(withAllowedCharacters: plain).flatMap { URL(string: "\(WidgetLink.scheme)://\(host)/\($0)") }
    }

    /// The tag a link leads to; nil when it is not a tag's link.
    static func tag(of url: URL) -> String? {
        guard url.scheme?.lowercased() == WidgetLink.scheme, url.host()?.lowercased() == host else { return nil }
        // Already unescaped.
        guard let tag = url.pathComponents.dropFirst().first?.lowercased() else { return nil }
        return Tags.all(in: Tags.label(tag)) == [tag] ? tag : nil
    }

    /// The text with each #tag and @person in it made a link. Text that is a link already is left alone.
    static func linked(_ text: AttributedString) -> AttributedString {
        var out = text
        let chars = text.characters
        var i = chars.startIndex
        var before: Character? = nil
        while i < chars.endIndex {
            let mark = chars[i]
            var end = chars.index(after: i)
            // An `@` right after a letter or digit is an email address (as in `Tags.people`).
            let starts = mark == "#" || mark == "@" && !(before.map { $0.isLetter || $0.isNumber } ?? false)
            if starts {
                while end < chars.endIndex, isTagCharacter(chars[end]) { end = chars.index(after: end) }
                let name = String(chars[i..<end]).dropFirst().lowercased()
                if !name.isEmpty, mark == "#" || !Tags.holders.contains(name),
                   !text[i..<end].runs.contains(where: { $0.link != nil }), let url = url(mark == "#" ? name : "@" + name) {
                    out[i..<end].link = url
                    out[i..<end].underlineStyle = .single
                }
            }
            before = chars[chars.index(before: end)]
            i = end
        }
        return out
    }
    static func linked(_ text: String) -> AttributedString { linked(AttributedString(text)) }

    private static func isTagCharacter(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" || c == "-" }
}

/// Everything with one tag, wherever it is in the outline: what the tag's page lists.
struct TagCollection {
    struct Entry: Identifiable {
        let node: Node
        /// The titles of the items it is under, from the top level down.
        let path: [String]
        var id: UUID { node.id }
    }
    /// Not done, and done; each in the outline's order, quick notes last.
    let open: [Entry]
    let done: [Entry]

    init(tag: String, nodes: [Node]) {
        let kids = Dictionary(grouping: nodes, by: \.parentID).mapValues { $0.sorted { ($0.position, $0.createdAt) < ($1.position, $1.createdAt) } }
        var found: [Entry] = []
        func walk(_ parent: UUID?, _ path: [String], _ depth: Int) {
            guard depth < 256 else { return }   // the limit stops a loop in bad data
            for n in kids[parent] ?? [] {
                if n.tags.contains(tag) { found.append(Entry(node: n, path: path)) }
                walk(n.id, path + [n.title.isEmpty ? "Untitled" : n.title], depth + 1)
            }
        }
        walk(nil, [], 0)
        walk(Node.quickNotesID, ["Quick notes"], 0)
        open = found.filter { $0.node.state != .done }
        done = found.filter { $0.node.state == .done }
    }
}
