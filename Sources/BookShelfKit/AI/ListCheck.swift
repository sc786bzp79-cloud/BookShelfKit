import Foundation
import UIKit

/// One book Claude found in a shared list.
struct ListPick: Codable, Hashable, Identifiable {
    var id: String { title.lowercased() }
    let title: String
    let author: String
    let score: Double
    let reason: String
    let alreadyRead: Bool?
}

struct ListReply: Codable {
    let message: String
    let books: [ListPick]?
}

/// One message in the "Check a list" chat.
struct ChatTurn: Identifiable {
    let id = UUID()
    let isUser: Bool
    var text: String
    var imageData: Data? = nil
    /// Text of a linked page that was sent along with the message.
    var attachedLinkText: String? = nil
    var reply: ListReply? = nil
    /// Claude's raw reply, sent back as history for follow-up questions.
    var rawReply: String? = nil
}

/// Where a found book stands in your library.
enum PickStatus {
    case new, read, owned, onLists

    var label: String {
        switch self {
        case .new: return "New"
        case .read: return "Already read"
        case .owned: return "You own it"
        case .onLists: return "Already on your lists"
        }
    }

    var canAdd: Bool { self == .new }
}

/// Gets readable text from a link (Reddit threads get special handling).
enum LinkFetcher {
    static func firstURL(in text: String) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        return detector.firstMatch(in: text, range: range)?.url
    }

    static func fetchText(_ url: URL) async -> String? {
        if url.host?.contains("reddit.com") == true || url.host?.contains("redd.it") == true,
           let text = await reddit(url) {
            return text
        }
        return await webPage(url)
    }

    private static func get(_ url: URL) async -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("Mozilla/5.0 (iPad; BookShelf personal app)", forHTTPHeaderField: "User-Agent")
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return result.0
    }

    /// Reddit serves any thread as JSON if you add ".json" to its address.
    private static func reddit(_ url: URL) async -> String? {
        var c = URLComponents(url: url, resolvingAgainstBaseURL: false)
        c?.query = nil
        guard var path = c?.path else { return nil }
        if path.hasSuffix("/") { path.removeLast() }
        c?.path = path + ".json"
        c?.queryItems = [URLQueryItem(name: "limit", value: "300"), URLQueryItem(name: "raw_json", value: "1")]
        guard let jsonURL = c?.url,
              let data = await get(jsonURL),
              let listing = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              listing.count >= 1 else { return nil }

        func children(_ item: [String: Any]) -> [[String: Any]] {
            ((item["data"] as? [String: Any])?["children"] as? [[String: Any]]) ?? []
        }
        var lines: [String] = []
        if let post = children(listing[0]).first?["data"] as? [String: Any] {
            lines.append("Post title: \(post["title"] as? String ?? "")")
            if let body = post["selftext"] as? String, !body.isEmpty { lines.append(body) }
        }
        if listing.count > 1 {
            lines.append("Comments:")
            for comment in children(listing[1]).prefix(150) {
                if let body = (comment["data"] as? [String: Any])?["body"] as? String {
                    lines.append("- " + body.replacingOccurrences(of: "\n", with: " "))
                }
            }
        }
        let text = lines.joined(separator: "\n")
        return text.isEmpty ? nil : String(text.prefix(60_000))
    }

    private static func webPage(_ url: URL) async -> String? {
        guard let data = await get(url) else { return nil }
        var html = String(decoding: data, as: UTF8.self)
        for pattern in ["<script[\\s\\S]*?</script>", "<style[\\s\\S]*?</style>", "<[^>]+>"] {
            html = html.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
        }
        for (entity, char) in [("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"), ("&nbsp;", " "), ("&amp;", "&")] {
            html = html.replacingOccurrences(of: entity, with: char)
        }
        let text = html.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.count < 50 ? nil : String(text.prefix(60_000))
    }
}

/// Shrinks photos before sending them, which keeps requests fast and cheap.
enum ImagePrep {
    static func jpeg(_ data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let maxSide: CGFloat = 1568
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return resized.jpegData(compressionQuality: 0.8)
    }
}
