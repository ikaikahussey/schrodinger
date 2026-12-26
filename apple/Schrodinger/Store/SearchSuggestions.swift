import Foundation

/// What the search bar offers while a word is typed in it: the saved views, tags and filters (Mine, AI, Review…)
/// that the word begins to name. Nothing is offered until something is typed.
enum SearchSuggestion: Equatable, Identifiable {
    case view(SavedView)
    /// A tag as kept in a set of tags: "call", "@keoni" (see `Tags`).
    case tag(String)
    case filter(OutlineView.Filter)

    var id: String {
        switch self {
        case .view(let v): "view " + v.id.uuidString
        case .tag(let t): "tag " + t
        case .filter(let f): "filter " + f.rawValue
        }
    }

    /// The most suggestions shown at once (the row scrolls sideways).
    static let limit = 12

    /// The word being typed: what follows the last space, lowercased. Empty after a space.
    static func word(_ search: String) -> String {
        search.split(omittingEmptySubsequences: false, whereSeparator: \.isWhitespace).last.map { $0.lowercased() } ?? ""
    }
    /// The search without the word being typed; what is left ends in a space, ready for the next word.
    static func droppingWord(_ search: String) -> String {
        guard let end = search.lastIndex(where: \.isWhitespace) else { return "" }
        let kept = search[...end]
        return kept.allSatisfy(\.isWhitespace) ? "" : String(kept)
    }
    /// The search with the word being typed completed to `tag`, ready for the next word.
    static func completing(_ search: String, with tag: String) -> String {
        droppingWord(search) + Tags.label(tag) + " "
    }

    /// The suggestions for `search`: saved views, then tags, then filters, each in the order given. "#" offers every
    /// hashtag and "@" every person; a plain word offers whatever has a word starting with it. A view is offered when
    /// every word typed starts a word of its name, since going to it replaces the whole search. Tags already in the
    /// search and the filter that is on are left out.
    static func all(for search: String, views: [SavedView], tags: [String], filter: OutlineView.Filter) -> [SearchSuggestion] {
        let word = Self.word(search)
        guard !word.isEmpty else { return [] }
        let terms = SavedView.terms(search)
        let used = Set(terms.compactMap { Tags.tag(term: $0) })
        let free = tags.filter { !used.contains($0) }
        let out: [SearchSuggestion]
        if word.hasPrefix("#") {
            out = free.filter { !$0.hasPrefix("@") && $0.hasPrefix(word.dropFirst()) }.map { .tag($0) }
        } else if word.hasPrefix("@") {
            out = free.filter { $0.hasPrefix(word) }.map { .tag($0) }
        } else {
            let named = views.filter { v in terms.allSatisfy { starts(v.name, $0) } }
            let tagged = free.filter { ($0.hasPrefix("@") ? $0.dropFirst() : $0[...]).hasPrefix(word) }
            let filters = OutlineView.Filter.allCases.filter { $0 != .all && $0 != filter && starts($0.label, word) }
            out = named.map { .view($0) } + tagged.map { .tag($0) } + filters.map { .filter($0) }
        }
        return Array(out.prefix(limit))
    }
    /// A word of `name` starts with `word` (lowercase).
    private static func starts(_ name: String, _ word: String) -> Bool {
        name.lowercased().split(whereSeparator: \.isWhitespace).contains { $0.hasPrefix(word) }
    }
}
