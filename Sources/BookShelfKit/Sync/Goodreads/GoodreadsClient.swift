import Foundation

/// Reads a Goodreads shelf through the public bookshelf widget (no sign-in).
/// Limits: newest 100 books per shelf, no dates.
enum GoodreadsClient {
    struct Item {
        let title: String
        let author: String
    }

    static func fetchShelf(userID: String, shelf: GoodreadsShelf) async throws -> [Item] {
        var components = URLComponents(string: "https://www.goodreads.com/review/custom_widget/\(userID).\(shelf.rawValue)")!
        components.queryItems = [
            URLQueryItem(name: "shelf", value: shelf.rawValue),
            URLQueryItem(name: "num_books", value: "100"),
            URLQueryItem(name: "sort", value: "date_added"),
            URLQueryItem(name: "order", value: "d"),
            // A fresh widget_id avoids Goodreads' cached copy.
            URLQueryItem(name: "widget_id", value: String(Int(Date().timeIntervalSince1970 * 1000))),
        ]
        var request = URLRequest(url: components.url!)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return parse(String(decoding: data, as: UTF8.self))
    }

    /// The widget is JavaScript that holds an escaped HTML string.
    static func parse(_ js: String) -> [Item] {
        var html = js
        let escapes = ["\\\"": "\"", "\\/": "/", "\\n": "\n", "\\'": "'",
                       "\\u0026": "&", "\\u003c": "<", "\\u003e": ">"]
        for (from, to) in escapes { html = html.replacingOccurrences(of: from, with: to) }

        var items: [Item] = []
        for block in html.components(separatedBy: "gr_custom_each_container").dropFirst() {
            guard block.contains("/book/show/"),
                  let titleHTML = firstMatch(#"gr_custom_title[^>]*>(.*?)</div>"#, in: block) else { continue }
            let title = clean(titleHTML)
            let author = firstMatch(#"/author/show/[^"]*"[^>]*>(.*?)</a>"#, in: block).map(clean) ?? ""
            if !title.isEmpty { items.append(Item(title: title, author: author)) }
        }
        return items
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > 1,
              let r = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }

    private static func clean(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (entity, char) in [("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"), ("&apos;", "'"),
                               ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&amp;", "&")] {
            t = t.replacingOccurrences(of: entity, with: char)
        }
        return t.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
