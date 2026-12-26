import XCTest
@testable import Schrodinger

/// A result's page: its header is the attachment's name, and its text is edited block by block.
@MainActor
final class ResultTextTests: XCTestCase {
    func testHeaderIsTheAttachmentsName() throws {
        let title = "Memo: A/B\nteam"
        XCTAssertEqual(AttachmentInfo.resultRow(title: title, artifact: "# Something else\n\nText")?.name, ResultText.name(for: title))
        XCTAssertEqual(ResultText.name(for: title), "Memo: A/B team")
        XCTAssertEqual(ResultText.name(for: " "), "Result")
        // What leaves the app starts with the same name, in place of the title the AI wrote.
        XCTAssertEqual(ResultFile(title: title, markdown: "# Something else\n\nText").contents, "# Memo: A/B team\n\nText")
        XCTAssertEqual(ResultFile(title: "Plan", markdown: "Text").contents, "# Plan\n\nText")
        // Several headings of the top level are sections: none is lost.
        XCTAssertEqual(ResultFile(title: "Plan", markdown: "# One\na\n# Two").contents, "# Plan\n\n# One\na\n# Two")
        XCTAssertEqual(ResultFile(title: "", markdown: "# One\n\na").contents, "# One\n\na")
    }

    func testBadgeTakesALeadingEmoji() {
        XCTAssertEqual(ResultText.badge("🌊 Harbor").emoji, "🌊")
        XCTAssertEqual(ResultText.badge("🌊 Harbor").rest, "Harbor")
        XCTAssertEqual(ResultText.badge("❤️ Notes").emoji, "❤️")
        XCTAssertNil(ResultText.badge("3 plans").emoji)
        XCTAssertNil(ResultText.badge("#tag").emoji)
        XCTAssertEqual(ResultText.badge("🌊").rest, "🌊")
        XCTAssertNil(ResultText.badge("🌊").emoji)
    }

    func testBlocks() {
        let text = "# Title\n\nOne\nstill one\n## Part\nTwo\n\n- a\n  - b\n\n  more\n- c\n\n```\nx\n\n# y\n```\n| a | b |\n|---|---|\n| 1 | 2 |"
        XCTAssertEqual(ResultText.blocks(text).map(\.text),
                       ["One\nstill one", "## Part", "Two", "- a\n  - b\n\n  more\n- c", "```\nx\n\n# y\n```", "| a | b |\n|---|---|\n| 1 | 2 |"])
        XCTAssertEqual(ResultText.blocks(""), [])
        XCTAssertEqual(ResultText.blocks("# Only a title"), [])
        XCTAssertEqual(ResultText.blocks("```\nopen\n\nstill").map(\.text), ["```\nopen\n\nstill"])
        XCTAssertEqual(ResultText.blocks("a\n\n<pre>\nb\n\nc</pre>").count, 1)
        // A tag closed in another block is still read as a tag.
        XCTAssertEqual(Markdown.blocks("<findings>", whole: "<findings>\n\nGood\n\n</findings>"), [.paragraph("**Findings**")])
    }

    func testEditingOneBlockLeavesTheRest() {
        let text = "# Title\n\nOne\n\n\nTwo  \n## Part\nThree"
        let b = ResultText.blocks(text)
        XCTAssertEqual(ResultText.replacing(b[1], with: "2\n\n2b", in: text), "# Title\n\nOne\n\n\n2\n\n2b\n## Part\nThree")
        XCTAssertEqual(ResultText.replacing(b[0], with: b[0].text, in: text), text)
        // A block emptied goes, and its neighbours do not run together.
        XCTAssertEqual(ResultText.blocks(ResultText.replacing(b[2], with: " ", in: text)).map(\.text), ["One", "Two  ", "Three"])
        XCTAssertEqual(ResultText.appending("New", to: "Old\n"), "Old\n\nNew")
        XCTAssertEqual(ResultText.marks("## Part").marks, "## ")
        XCTAssertEqual(ResultText.marks("## Part").words, "Part")
        XCTAssertEqual(ResultText.marks("Text").marks, "")
    }
}
