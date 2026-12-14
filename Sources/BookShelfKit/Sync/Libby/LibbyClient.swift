import Foundation

/// Availability of one format at your library.
struct LibbyAvailability: Codable, Hashable, Sendable {
    var available: Bool
    var waitDays: Int?
    var holds: Int?
    var copies: Int?

    /// e.g. "Available now", "~21 day wait", "12 holds"
    var summary: String {
        if available { return "Available now" }
        if let d = waitDays, d > 0 { return d >= 7 ? "~\(Int((Double(d) / 7).rounded())) wk wait" : "~\(d) day wait" }
        if let h = holds { return "\(h) on hold" }
        return "Waitlist"
    }
}

struct LibbyResult: Sendable {
    var audiobook: LibbyAvailability?
    var ebook: LibbyAvailability?
}

/// Checks your library's Libby catalog through OverDrive's public catalog API
/// (the one the Libby app uses for search). No sign-in needed, just the library's code.
enum LibbyClient {
    private struct Response: Decodable { let items: [Item]? }
    private struct Item: Decodable {
        struct MediaType: Decodable { let id: String? }
        let title: String?
        let type: MediaType?
        let isAvailable: Bool?
        let estimatedWaitDays: Int?
        let holdsCount: Int?
        let ownedCopies: Int?
    }

    static func check(libraryKey: String, title: String, author: String) async -> LibbyResult? {
        let key = libraryKey.trimmingCharacters(in: .whitespaces).lowercased()
        guard !key.isEmpty,
              var c = URLComponents(string: "https://thunder.api.overdrive.com/v2/libraries/\(key)/media") else { return nil }
        c.queryItems = [
            URLQueryItem(name: "query", value: "\(title) \(author)"),
            URLQueryItem(name: "perPage", value: "10"),
        ]
        guard let url = c.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200,
              let response = try? JSONDecoder().decode(Response.self, from: result.0) else { return nil }

        let wanted = Book.key(title)
        let matches = (response.items ?? []).filter { Book.key($0.title ?? "") == wanted }

        func best(_ typeID: String) -> LibbyAvailability? {
            let options = matches
                .filter { $0.type?.id == typeID && ($0.ownedCopies ?? 1) > 0 }
                .map { LibbyAvailability(available: $0.isAvailable ?? false,
                                         waitDays: $0.estimatedWaitDays,
                                         holds: $0.holdsCount,
                                         copies: $0.ownedCopies) }
            // Prefer a copy that's available now, then the shortest wait.
            return options.first(where: \.available)
                ?? options.min { ($0.waitDays ?? .max) < ($1.waitDays ?? .max) }
        }
        return LibbyResult(audiobook: best("audiobook"), ebook: best("ebook"))
    }
}
