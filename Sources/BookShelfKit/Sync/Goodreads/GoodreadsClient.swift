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

        // Each book has a title block and, right after it, an author block:
        //   <div class="gr_custom_title_123"><a ...>Title</a></div>
        //   <div class="gr_custom_author_123">by <a ...>Author</a></div>
        let titles = allMatches(#"class="gr_custom_title[^"]*"[^>]*>(.*?)</div>"#, in: html)
        let authors = allMatches(#"class="gr_custom_author[^"]*"[^>]*>(.*?)</div>"#, in: html)

        var items: [Item] = []
        for (index, title) in titles.enumerated() {
            // Pair each title with the first author block that comes after it.
            let next = index + 1 < titles.count ? titles[index + 1].location : Int.max
            let author = authors.first { $0.location > title.location && $0.location < next }
            let name = clean(title.text)
            var by = author.map { clean($0.text) } ?? ""
            if by.lowercased().hasPrefix("by ") { by = String(by.dropFirst(3)) }
            if !name.isEmpty { items.append(Item(title: name, author: by)) }
        }
        return items
    }

    private static func allMatches(_ pattern: String, in text: String) -> [(location: Int, text: String)] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive]) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { m in
            guard m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: text) else { return nil }
            return (m.range.location, String(text[r]))
        }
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
