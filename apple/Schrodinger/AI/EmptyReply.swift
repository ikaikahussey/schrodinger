import Foundation

/// Why a model came back with nothing the app can use, and what the owner can do about it. Built from the reply
/// itself (its stop reason, its blocks, its token count), so the message says what happened rather than only that
/// nothing came back. Pure: no network, no store.
struct EmptyReply: Equatable, Sendable {
    enum Cause: String, Codable, Sendable {
        /// The model declined the request.
        case refused
        /// The reply ran out of room (max_tokens) before any answer was written.
        case cutOff
        /// The item, its files and the prompt were more than the model can read at once.
        case contextFull
        /// The model searched or fetched pages and stopped there, with no answer written.
        case toolsOnly
        /// A web search or fetch failed and the model wrote nothing after it.
        case searchFailed
        /// The model ended its turn without writing anything.
        case nothingWritten
        /// Text came back, but nothing was left once the app took out what it can't use (links to unknown items,
        /// empty code fences, a bare heading).
        case cleanedAway
    }

    /// What the owner can do, as a button where the app offers one.
    enum Fix: String, Codable, Sendable {
        /// Run it again as it is: the cause is often passing.
        case retry
        /// Run it again with more room to write (the app does this once by itself).
        case retryRoomier
        /// Change the item or prompt (shorter, fewer files, different wording).
        case editItem
        /// Pick another model or provider in Settings.
        case changeModel
    }

    let cause: Cause
    let fix: Fix
    /// What happened, in a sentence.
    let why: String
    /// What to do, in a sentence.
    let todo: String
    /// The facts behind it, for a bug report: stop reason, tokens written, the kinds of blocks in the reply, model.
    let details: String

    /// The line shown on the item and in the failure alert.
    var message: String { "The model returned nothing. \(why) \(todo)" }

    /// Worth one automatic retry before the owner is asked: a passing hiccup, or a reply that only needs more room.
    var retriesItself: Bool { fix == .retry || fix == .retryRoomier }

    // MARK: Claude (Anthropic Messages API)

    /// Reads an Anthropic Messages reply that held no usable text and no tool call.
    static func claude(_ json: [String: Any], model: String) -> EmptyReply {
        let stop = json["stop_reason"] as? String ?? ""
        let content = json["content"] as? [[String: Any]] ?? []
        let kinds = content.compactMap { $0["type"] as? String }
        let usage = json["usage"] as? [String: Any] ?? [:]
        let out = usage["output_tokens"] as? Int
        let input = usage["input_tokens"] as? Int
        var facts = ["stop: \(stop.isEmpty ? "none" : stop)"]
        if let out { facts.append("\(out) tokens written") }
        if let input { facts.append("\(input) tokens read") }
        facts.append(kinds.isEmpty ? "no content blocks" : "blocks: " + kinds.joined(separator: ", "))
        if !model.isEmpty { facts.append("model: \(model)") }
        let details = facts.joined(separator: " · ")

        let toolErrors = content.compactMap(Self.toolError)
        switch stop {
        case "refusal":
            return EmptyReply(cause: .refused, fix: .editItem,
                              why: "It declined this request.",
                              todo: "Reword the item or the prompt, or pick another model in Settings.", details: details)
        case "model_context_window_exceeded":
            return EmptyReply(cause: .contextFull, fix: .editItem,
                              why: "The item, its files and the prompt were more than the model can read at once.",
                              todo: "Take off large attachments or split the item, then try again.", details: details)
        case "max_tokens":
            return EmptyReply(cause: .cutOff, fix: .retryRoomier,
                              why: "It ran out of room before writing an answer.",
                              todo: "Make the request narrower, or pick a model in Settings that writes longer replies.",
                              details: details)
        default: break
        }
        if let err = toolErrors.first {
            return EmptyReply(cause: .searchFailed, fix: .retry,
                              why: "A web search or page fetch failed (\(err)) and nothing was written after it.",
                              todo: "Try again. If it fails the same way, remove links the AI can't open from the item.",
                              details: details)
        }
        if kinds.contains(where: { $0 != "text" }) {
            return EmptyReply(cause: .toolsOnly, fix: .retry,
                              why: "It searched the web but stopped before writing an answer.",
                              todo: "Try again. If it keeps happening, pick another model in Settings.", details: details)
        }
        return EmptyReply(cause: .nothingWritten, fix: .retry,
                          why: "It ended without writing anything.",
                          todo: "Try again. If it keeps happening, reword the item or pick another model in Settings.", details: details)
    }

    /// The error code of a failed server tool block (web search, web fetch), if it is one.
    private static func toolError(_ block: [String: Any]) -> String? {
        guard let type = block["type"] as? String, type.hasSuffix("_tool_result"),
              let inner = block["content"] as? [String: Any], (inner["type"] as? String ?? "").hasSuffix("_error") else { return nil }
        return inner["error_code"] as? String ?? "error"
    }

    // MARK: Models run by the app (Apple Intelligence, a local server)

    /// A local server (OpenAI chat completions) answered with no text. `finish` is the choice's finish_reason.
    static func local(finish: String?, model: String) -> EmptyReply {
        let details = "finish: \(finish ?? "none")" + (model.isEmpty ? "" : " · model: \(model)")
        switch finish {
        case "length":
            return EmptyReply(cause: .cutOff, fix: .editItem,
                              why: "It ran out of room before writing an answer.",
                              todo: "Load the model with a larger context length in Ollama or LM Studio, or make the request narrower.",
                              details: details)
        case "content_filter":
            return EmptyReply(cause: .refused, fix: .editItem,
                              why: "Its content filter stopped the reply.",
                              todo: "Reword the item or the prompt, or pick another model in Settings.", details: details)
        default:
            return EmptyReply(cause: .nothingWritten, fix: .retry,
                              why: "It ended without writing anything. Small local models often do this with long prompts or tools.",
                              todo: "Try again, or pick a larger model in Settings.", details: details)
        }
    }

    /// Apple Intelligence answered with no text.
    static func onDevice() -> EmptyReply {
        EmptyReply(cause: .nothingWritten, fix: .changeModel,
                   why: "Apple Intelligence wrote nothing. Its on-device model reads only a short prompt.",
                   todo: "Try again with a shorter item, or switch to Claude in Settings for longer work.",
                   details: "provider: Apple Intelligence")
    }

    /// Text came back but none of it could be used once cleaned. `kind` names the work: "weave", "prompt".
    static func cleanedAway(kind: String, raw: String) -> EmptyReply {
        let sample = raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120)
        return EmptyReply(cause: .cleanedAway, fix: .retry,
                          why: "Its reply held nothing usable once links to unknown items and empty formatting were taken out.",
                          todo: kind == "weave" ? "Try again. If it keeps happening, give the items under this one more text to weave."
                                                : "Try again. If it keeps happening, reword the prompt to ask for the result as plain text.",
                          details: "\(raw.count) characters came back" + (sample.isEmpty ? "" : ": \"\(sample)\""))
    }
}

/// Thrown by a provider the app runs itself when the model wrote nothing.
struct EmptyReplyError: LocalizedError {
    let reply: EmptyReply
    var errorDescription: String? { reply.message }
}
