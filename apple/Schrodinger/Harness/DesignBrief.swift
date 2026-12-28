import Foundation

/// Design prompts. Claude Design (Anthropic's design canvas) is part of Claude's own apps, used with a Claude
/// subscription; it is not offered through the Anthropic API, which is what this app calls, and Apple Intelligence
/// and a local model have nothing like it. So the AI here cannot use it, and cannot make images.
///
/// What the app does instead: a prompt or a hand-off that asks for a design is caught before it is sent
/// (`isDesign`), and rules are added to what the model is told (`rules`): do the design as text (the decisions, then
/// one self-contained SVG or HTML file), and end with a prompt the owner can paste into Claude's own app to have
/// the design made in Claude Design. The owner's words are not changed. It can be turned off in Settings.
/// Pure functions: no store here.
enum DesignBrief {
    /// The limitation, in the words shown to the owner (Settings, the prompt sheet).
    static let limitation = "Claude Design is part of Claude\u{2019}s own apps and is not offered through the Anthropic API, so the AI in Schrodinger's Tasks cannot use it or make images."
    /// What happens to a design prompt, in the words shown to the owner.
    static let remedy = "A prompt or hand-off that asks for a design gets design guidance added: the result is the design written out (layout, type, colors, copy), a self-contained SVG or HTML file, and a prompt to paste into Claude Design."

    /// Things that are designed, named outright. A text that names one is a design prompt.
    private static let things = [
        "mock-?ups?", "mock ups?", "wire-?frames?", "logos?", "posters?", "fl[iy]ers?", "brochures?", "landing pages?", "home ?pages?",
        "banners?", "infographics?", "business cards?", "letterheads?", "style guides?", "colou?r (palettes?|schemes?)",
        "mood ?boards?", "app icons?", "icon sets?", "claude design",
    ]
    /// "Design" in a sense that is not visual: these are taken out before the word is looked for.
    private static let otherSenses = [
        "(research|study|experimental|survey|instructional|curriculum|system|systems|database|schema|api|software|policy|program|organizational|mechanism|by) design",
        "design(ed)? (a |an |the )?(study|survey|experiment|curriculum|policy|program|process|system|database|schema|api|plan)",
    ]

    /// The texts ask for a visual design: one names a designed thing, or uses "design" or "redesign" in the visual
    /// sense, or says UI or UX (capitals only: "ui" is a word in other languages).
    static func isDesign(_ texts: [String]) -> Bool {
        let raw = texts.joined(separator: "\n")
        if raw.range(of: "\\b(UI|UX)\\b", options: .regularExpression) != nil { return true }
        var text = raw.lowercased()
        if text.range(of: "\\b(" + things.joined(separator: "|") + ")\\b", options: .regularExpression) != nil { return true }
        for sense in otherSenses { text = text.replacingOccurrences(of: "\\b" + sense + "\\b", with: " ", options: .regularExpression) }
        return text.range(of: "\\b(re-?)?design(s|ed|ing|er|ers)?\\b", options: .regularExpression) != nil
    }

    /// The rules added to what the model is told. `spinOff`: the result is cut into items at its "## " headings.
    static func rules(spinOff: Bool = false) -> [String] {
        var rules = [
            "This asks for a design. You cannot make images, and Claude Design is not available to you here: do the design yourself, as text.",
            "Begin with the decisions, briefly: who it is for and what it must get across; the layout (what goes where, in order of emphasis); the type (families, sizes, weights); the colors (each with its hex value and its role); and the exact copy.",
            "Use what the material says about brand, colors, fonts, size and format. Where it says nothing, choose, and say each choice in one line. Do not ask.",
            "Then give the design itself as one complete file in a fenced code block: SVG for a graphic of a fixed size (logo, icon, poster, flyer, card), HTML with its CSS inline for a page or a screen. The file stands alone: no outside files, scripts, fonts or images. Real copy, no placeholder text. State the size it is made for (print size, or screen width).",
            "Keep text legible: a contrast of at least 4.5 to 1, and nothing smaller than 11 pt in print or 16 px on a phone.",
            "End with a section titled \"Prompt for Claude Design\": a prompt, in a fenced code block, that the owner can paste into Claude's own app to have this made there. It carries every decision above, so it works without this conversation.",
            "If what is asked for is not a visual design after all (a plan, a list, a critique), ignore these design rules.",
        ]
        if spinOff {
            rules.append("Each part is one design (a variant, a screen, a piece), complete under its heading with its own file. The Claude Design prompt is the last part.")
        }
        return rules
    }

    /// The rules as a block to put after a system prompt.
    static func block(spinOff: Bool = false) -> String {
        "Design rules:\n" + rules(spinOff: spinOff).map { "- " + $0 }.joined(separator: "\n")
    }

    /// `system` with the design rules after it when `texts` ask for a design and the guidance is on; otherwise as it is.
    static func edited(system: String, texts: [String], spinOff: Bool = false, enabled: Bool) -> String {
        guard enabled, isDesign(texts) else { return system }
        return system + "\n\n" + block(spinOff: spinOff)
    }

    /// For a model that reads little (on device): the same, in a few lines.
    static let short = "This asks for a design. You cannot make images. Write the design out: layout, type, colors with hex values, and the exact copy; then a self-contained SVG or HTML file in a code block; then a prompt the owner can paste into Claude Design."
}
