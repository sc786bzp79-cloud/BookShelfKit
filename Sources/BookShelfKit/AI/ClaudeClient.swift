import Foundation

/// Talks to Claude through the Claude API.
enum ClaudeClient {
    /// Claude Haiku 5.5: the cheapest current model, and it can read photos.
    static let model = "claude-haiku-5-5"

    struct Pick: Decodable, Identifiable, Hashable {
        var id: String { title }
        let title: String
        let author: String
        let reason: String
        let inLibrary: Bool?
    }

    enum ClaudeError: LocalizedError {
        case http(Int, String)
        case badReply

        var errorDescription: String? {
            switch self {
            case .http(let code, let message):
                return code == 401 ? "Your Claude API key was rejected. Check it in the Accounts tab." : "Claude error \(code): \(message)"
            case .badReply:
                return "Claude's reply couldn't be read. Try again."
            }
        }
    }

    // MARK: Prompts

    static let suggestSystemPrompt = """
    You are a thoughtful reading advisor. Recommend exactly 3 books for the reader to read next.
    Rules:
    - Strongly prefer books from their candidate list: owned books first, then wishlist / want-to-read.
    - At most 1 pick may be a book that is not in their library, and only if it is clearly a better fit.
    - Never recommend a book they have already read.
    - Base picks on what they read recently and what they seem to enjoy. Vary the picks (different authors).
    - If they say what they're in the mood for, respect it (e.g. "short" means under about 10 hours or 300 pages).
    - Each reason is 1-2 sentences and refers to specific books they've read.
    Reply with JSON only, no other text, in this shape:
    {"picks":[{"title":"...","author":"...","reason":"...","inLibrary":true}]}
    """

    static let listSystemPrompt = """
    You help a reader decide which books from a list are worth their time.
    The user shares a list of books: pasted text, the text of a web page such as a Reddit thread, or a photo.
    - Find every distinct book in it (use the correct full title and author, fixing typos or partial names).
    - For each, score 1-10 how much THIS reader would enjoy it, based on what they've read, and give a one-sentence reason that mentions books they've read.
    - Set alreadyRead to true if it's in their read list.
    - Sort books by score, highest first. Leave out anything that isn't a book.
    - "message" is 1-3 friendly sentences: the overall verdict and your top recommendation. If the user asks a follow-up question, answer it in "message" and return books only if relevant.
    Reply with JSON only, no other text, in this shape:
    {"message":"...","books":[{"title":"...","author":"...","score":8,"reason":"...","alreadyRead":false}]}
    """

    // MARK: Requests

    /// Sends a conversation and returns Claude's text reply.
    /// Each message is ["role": "user" | "assistant", "content": String or [content blocks]].
    static func send(apiKey: String, system: String, messages: [[String: Any]], maxTokens: Int = 2000) async throws -> String {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        let body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "system": system,
            "messages": messages,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw ClaudeError.http(code, errorMessage(from: data)) }

        struct Message: Decodable {
            struct Block: Decodable { let type: String; let text: String? }
            let content: [Block]
        }
        let message = try JSONDecoder().decode(Message.self, from: data)
        return message.content.compactMap(\.text).joined()
    }

    static func suggest(apiKey: String, prompt: String) async throws -> [Pick] {
        struct Picks: Decodable { let picks: [Pick] }
        let text = try await send(apiKey: apiKey, system: suggestSystemPrompt,
                                  messages: [["role": "user", "content": prompt]], maxTokens: 1500)
        return try decodeJSON(Picks.self, from: text).picks
    }

    /// Pulls the JSON object out of a reply, even if Claude wrapped it in other text.
    static func decodeJSON<T: Decodable>(_ type: T.Type, from text: String) throws -> T {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}") else { throw ClaudeError.badReply }
        guard let value = try? JSONDecoder().decode(T.self, from: Data(text[start...end].utf8)) else { throw ClaudeError.badReply }
        return value
    }

    private static func errorMessage(from data: Data) -> String {
        struct APIError: Decodable { struct Inner: Decodable { let message: String }; let error: Inner }
        return (try? JSONDecoder().decode(APIError.self, from: data))?.error.message
            ?? String(decoding: data, as: UTF8.self)
    }
}
