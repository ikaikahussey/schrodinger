import XCTest
@testable import Schrodinger

/// A reply with nothing usable in it: the message says why and what to do, and the details say what came back.
final class EmptyReplyTests: XCTestCase {
    func testRefusalAsksForRewording() {
        let r = EmptyReply.claude(["stop_reason": "refusal", "content": [[String: Any]](), "usage": ["input_tokens": 900, "output_tokens": 0]], model: "claude-sonnet-5-5")
        XCTAssertEqual(r.cause, .refused)
        XCTAssertEqual(r.fix, .editItem)
        XCTAssertFalse(r.retriesItself)
        XCTAssertTrue(r.message.hasPrefix("The model returned nothing."))
        XCTAssertTrue(r.message.contains("declined"))
        XCTAssertTrue(r.details.contains("stop: refusal"))
        XCTAssertTrue(r.details.contains("0 tokens written"))
        XCTAssertTrue(r.details.contains("900 tokens read"))
        XCTAssertTrue(r.details.contains("model: claude-sonnet-5-5"))
    }

    func testCutOffRetriesWithMoreRoom() {
        let r = EmptyReply.claude(["stop_reason": "max_tokens", "content": [["type": "server_tool_use"]]], model: "m")
        XCTAssertEqual(r.cause, .cutOff)
        XCTAssertEqual(r.fix, .retryRoomier)
        XCTAssertTrue(r.retriesItself)
    }

    func testContextWindow() {
        let r = EmptyReply.claude(["stop_reason": "model_context_window_exceeded"], model: "")
        XCTAssertEqual(r.cause, .contextFull)
        XCTAssertTrue(r.todo.contains("attachments"))
        XCTAssertFalse(r.details.contains("model:"), "no model named when none is known")
    }

    func testFailedSearchNamesTheError() {
        let json: [String: Any] = ["stop_reason": "end_turn", "content": [
            ["type": "server_tool_use", "name": "web_search"],
            ["type": "web_search_tool_result", "content": ["type": "web_search_tool_result_error", "error_code": "max_uses_exceeded"]],
        ]]
        let r = EmptyReply.claude(json, model: "m")
        XCTAssertEqual(r.cause, .searchFailed)
        XCTAssertTrue(r.why.contains("max_uses_exceeded"))
        XCTAssertTrue(r.details.contains("blocks: server_tool_use, web_search_tool_result"))
    }

    func testSearchedButWroteNothing() {
        let json: [String: Any] = ["stop_reason": "end_turn", "content": [
            ["type": "server_tool_use"], ["type": "web_search_tool_result", "content": [["type": "web_search_result"]]],
        ]]
        XCTAssertEqual(EmptyReply.claude(json, model: "m").cause, .toolsOnly)
    }

    func testEndedWithNothing() {
        let r = EmptyReply.claude(["stop_reason": "end_turn", "content": [[String: Any]](), "usage": ["output_tokens": 1]], model: "m")
        XCTAssertEqual(r.cause, .nothingWritten)
        XCTAssertEqual(r.fix, .retry)
        XCTAssertTrue(r.details.contains("no content blocks"))
        // A whitespace-only text block is still nothing written.
        XCTAssertEqual(EmptyReply.claude(["stop_reason": "end_turn", "content": [["type": "text", "text": "  "]]], model: "m").cause, .nothingWritten)
    }

    func testLocalFinishReasons() {
        XCTAssertEqual(EmptyReply.local(finish: "length", model: "llama").cause, .cutOff)
        XCTAssertEqual(EmptyReply.local(finish: "content_filter", model: "llama").cause, .refused)
        let r = EmptyReply.local(finish: nil, model: "llama")
        XCTAssertEqual(r.cause, .nothingWritten)
        XCTAssertEqual(r.details, "finish: none · model: llama")
    }

    func testCleanedAwayKeepsASample() {
        let r = EmptyReply.cleanedAway(kind: "weave", raw: "  [x](schrodinger://item/unknown)  ")
        XCTAssertEqual(r.cause, .cleanedAway)
        XCTAssertTrue(r.details.contains("schrodinger://item/unknown"))
        XCTAssertTrue(r.todo.contains("weave"))
        XCTAssertTrue(EmptyReply.cleanedAway(kind: "prompt", raw: "").todo.contains("prompt"))
    }

    func testErrorCarriesTheMessage() {
        let e = EmptyReplyError(reply: EmptyReply.onDevice())
        XCTAssertEqual(e.localizedDescription, e.reply.message)
    }

    /// A job saved before these fields existed still loads, and a failure's report holds the details.
    func testJobDecodesWithoutNewFields() throws {
        var job = AgentJob(kind: .prompt, title: "T")
        job.status = .failed
        job.error = "The model returned nothing."
        job.errorDetails = "stop: end_turn"
        XCTAssertEqual(job.failureReport, "The prompt failed: T\nThe model returned nothing.\nstop: end_turn")

        var data = try JSONEncoder().encode(job)
        var dict = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        dict.removeValue(forKey: "errorDetails"); dict.removeValue(forKey: "fix"); dict.removeValue(forKey: "autoRetried")
        data = try JSONSerialization.data(withJSONObject: dict)
        let old = try JSONDecoder().decode(AgentJob.self, from: data)
        XCTAssertNil(old.errorDetails)
        XCTAssertNil(old.fix)
    }
}
