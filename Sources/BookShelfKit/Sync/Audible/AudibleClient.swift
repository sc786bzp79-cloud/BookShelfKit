import Foundation

struct AudibleItem: Sendable {
    let asin: String
    let title: String
    let author: String
    let minutes: Int?
    let cover: String?
    let isFinished: Bool
    let percentComplete: Double?
}

/// Reads your Audible library and wishlist.
enum AudibleClient {
    private static let api = "https://api.audible.\(AudibleAuth.domain)/1.0"

    private struct Product: Decodable {
        struct Person: Decodable { let name: String? }
        let asin: String?
        let title: String?
        let authors: [Person]?
        let runtime_length_min: Int?
        let product_images: [String: String]?
        let is_finished: Bool?
        let percent_complete: Double?
        let content_type: String?

        var item: AudibleItem? {
            guard let asin, let title, content_type?.lowercased() != "podcast" else { return nil }
            return AudibleItem(asin: asin,
                               title: title,
                               author: authors?.compactMap(\.name).first ?? "",
                               minutes: runtime_length_min,
                               cover: product_images?["500"],
                               isFinished: is_finished ?? false,
                               percentComplete: percent_complete)
        }
    }

    static func library() async throws -> [AudibleItem] {
        struct Response: Decodable { let items: [Product]? }
        var all: [AudibleItem] = []
        for page in 1...20 {
            let r: Response = try await get("library", [
                "num_results": "1000",
                "page": "\(page)",
                "response_groups": "contributors,media,product_attrs,product_desc,is_finished,percent_complete",
                "image_sizes": "500",
                "sort_by": "-PurchaseDate",
            ])
            let items = r.items ?? []
            all += items.compactMap(\.item)
            if items.count < 1000 { break }
        }
        return all
    }

    static func wishlist() async throws -> [AudibleItem] {
        struct Response: Decodable { let products: [Product]? }
        var all: [AudibleItem] = []
        var seen = Set<String>()
        for page in 0..<40 {
            let r: Response = try await get("wishlist", [
                "num_results": "50",
                "page": "\(page)",
                "response_groups": "contributors,media,product_attrs,product_desc",
                "image_sizes": "500",
            ])
            let items = (r.products ?? []).compactMap(\.item).filter { seen.insert($0.asin).inserted }
            if items.isEmpty { break }
            all += items
        }
        return all
    }

    private static func get<T: Decodable>(_ path: String, _ params: [String: String]) async throws -> T {
        var c = URLComponents(string: "\(api)/\(path)")!
        c.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        let token = try await AudibleAuth.accessToken()
        var request = URLRequest(url: c.url!)
        request.timeoutInterval = 60
        request.setValue(token, forHTTPHeaderField: "x-amz-access-token")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            throw AudibleAuth.AuthError.registrationFailed("Audible returned \(code) for \(path).")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
