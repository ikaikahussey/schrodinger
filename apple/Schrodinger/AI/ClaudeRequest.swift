import Foundation

/// The Anthropic Messages API requests a job sends, and how its replies are read. A hand-off is one request: Claude
/// runs web search and web fetch on Anthropic's side (server tools), so the app does not have to stay awake to drive
/// each step, and it finishes by calling `submit_result`. Pure functions: no network here.
enum ClaudeRequest {
    static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    static let submitResult = "submit_result"
    static let submitSuggestions = "submit_suggestions"
    static let webFetchBeta = "web-fetch-2025-09-10"

    static func urlRequest(apiKey: String, serverTools: Bool) -> URLRequest {
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        if serverTools { req.setValue(webFetchBeta, forHTTPHeaderField: "anthropic-beta") }
        // The reply arrives all at once when the work is done, which can take minutes.
        req.timeoutInterval = 900
        return req
    }

    /// What the user message holds: the prompt alone, or the item's photos and files (content blocks, see
    /// `AttachmentPayload.blocks`) and then the prompt.
    static func content(prompt: String, attachments: [[String: Any]]) -> Any {
        guard !attachments.isEmpty else { return prompt }
        return attachments + [["type": "text", "text": prompt] as [String: Any]]
    }

    /// `moves`: the owner asked for items to be moved, so `submit_result` also takes moves.
    static func handoffBody(model: String, system: String, prompt: String, serverTools: Bool, attachments: [[String: Any]] = [], moves: Bool = false) -> [String: Any] {
        var tools: [[String: Any]] = []
        if serverTools {
            tools.append(["type": "web_search_20250305", "name": "web_search", "max_uses": 6])
            tools.append(["type": "web_fetch_20250910", "name": "web_fetch", "max_uses": 6])
        }
        tools.append(["name": submitResult,
                      "description": "Hand in the finished work and the changes to make to the owner's outline. Call exactly once, as your last step.",
                      "input_schema": HandoffResult.schema(moves: moves)])
        return ["model": model, "max_tokens": 8000, "system": system, "tools": tools,
                "messages": [["role": "user", "content": content(prompt: prompt, attachments: attachments)]]]
    }

    /// What a weave asks the model to be able to write, and what it asks for when the model refuses that much.
    static let weaveTokens = 16_000
    static let weaveFallbackTokens = 8_000
    /// The most an automatic retry after a reply cut off at its length limit asks for.
    static let roomierTokens = 32_000

    /// A weave: the threads go in, the piece comes back as the reply's text. No tools: the piece is made only from
    /// what is in the outline, and a reply cut off at the length limit is still a piece.
    static func weaveBody(model: String, system: String, prompt: String) -> [String: Any] {
        ["model": model, "max_tokens": weaveTokens, "system": system, "messages": [["role": "user", "content": prompt]]]
    }

    /// A prompt applied to an item: the item and the prompt go in, the result comes back as the reply's text. Web
    /// search and web fetch run on Anthropic's side when the key and model have them.
    static func promptBody(model: String, system: String, prompt: String, serverTools: Bool, attachments: [[String: Any]] = []) -> [String: Any] {
        var body = weaveBody(model: model, system: system, prompt: prompt)
        if !attachments.isEmpty { body["messages"] = [["role": "user", "content": content(prompt: prompt, attachments: attachments)]] }
        if serverTools {
            body["tools"] = [["type": "web_search_20250305", "name": "web_search", "max_uses": 6],
                             ["type": "web_fetch_20250910", "name": "web_fetch", "max_uses": 6]] as [[String: Any]]
        }
        return body
    }

    /// The text of a reply that comes after the last thing in it that is not text (a web search, a fetched page):
    /// the answer itself, without what was said on the way to it. nil when no text follows.
    static func finalText(_ json: [String: Any]) -> String? {
        let content = json["content"] as? [[String: Any]] ?? []
        let start = (content.lastIndex { $0["type"] as? String != "text" }).map { $0 + 1 } ?? 0
        let text = content[start...].compactMap { $0["text"] as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    static func suggestBody(model: String, system: String, prompt: String) -> [String: Any] {
        let item: [String: Any] = [
            "type": "object",
            "properties": [
                "parent_id": ["type": "string", "description": "The id (the text in square brackets) of the item the new task goes under"],
                "title": ["type": "string", "description": "The task, as a short imperative"],
                "assignee": ["type": "string", "enum": ["human", "ai", "shared"], "description": "ai = you could do it alone (research, drafting); human = only the owner can; shared = you prepare, the owner finishes"],
                "reason": ["type": "string", "description": "One short plain sentence: why this is worth doing now"],
                "due": ["type": "string", "description": "Optional date, YYYY-MM-DD, only when the outline or calendar implies one"],
            ],
            "required": ["parent_id", "title", "assignee", "reason"],
        ]
        let tool: [String: Any] = [
            "name": submitSuggestions,
            "description": "Recommend new tasks for the owner's outline. Call exactly once. An empty list is a fine answer.",
            "input_schema": ["type": "object", "properties": ["suggestions": ["type": "array", "items": item]], "required": ["suggestions"]],
        ]
        return ["model": model, "max_tokens": 2000, "system": system, "tools": [tool],
                "tool_choice": ["type": "tool", "name": submitSuggestions],
                "messages": [["role": "user", "content": prompt]]]
    }

    /// The request asks for tools Anthropic runs (web search, web fetch).
    static func hasServerTools(_ body: [String: Any]) -> Bool {
        (body["tools"] as? [[String: Any]] ?? []).contains { $0["type"] != nil }
    }
    /// The same request without web search and web fetch, for a key or model that can't use them.
    static func withoutServerTools(_ body: [String: Any]) -> [String: Any] {
        var b = body
        let own = (body["tools"] as? [[String: Any]] ?? []).filter { $0["type"] == nil }
        // A request left with no tools carries no tools key at all.
        if own.isEmpty { b.removeValue(forKey: "tools") } else { b["tools"] = own }
        return b
    }
    /// The request that continues a turn the API paused: the paused reply is sent back as it came.
    static func continued(_ body: [String: Any], assistantContent: [[String: Any]]) -> [String: Any] {
        var b = body
        var messages = body["messages"] as? [[String: Any]] ?? []
        messages.append(["role": "assistant", "content": assistantContent])
        b["messages"] = messages
        return b
    }

    enum Reply {
        /// Claude called one of the app's tools (`submit_result`, `submit_suggestions`).
        case tool(name: String, input: [String: Any])
        /// Claude answered in text without calling the tool.
        case text(String)
        /// The API paused a long turn; send `content` back to continue it.
        case paused([[String: Any]])
        case empty
    }

    static func interpret(_ json: [String: Any]) -> Reply {
        let content = json["content"] as? [[String: Any]] ?? []
        for block in content where block["type"] as? String == "tool_use" {
            let name = block["name"] as? String ?? ""
            if name == submitResult || name == submitSuggestions { return .tool(name: name, input: block["input"] as? [String: Any] ?? [:]) }
        }
        if json["stop_reason"] as? String == "pause_turn" { return .paused(content) }
        let text = content.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? .empty : .text(text)
    }

    /// The error message in an API error reply, if it has one.
    static func errorMessage(_ json: [String: Any]) -> String? {
        (json["error"] as? [String: Any])?["message"] as? String
    }
}
