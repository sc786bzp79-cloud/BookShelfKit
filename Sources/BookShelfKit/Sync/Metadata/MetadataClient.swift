import Foundation

struct BookDetails: Sendable {
    var pageCount: Int?
    var firstPublished: Int?
    var coverURL: String?
    var audioMinutes: Int?
}

/// Looks up book details from two free sources, no keys needed:
/// - Open Library: page count, first-published year, cover
/// - Audible's public catalog: audiobook length (and a cover fallback)
enum MetadataClient {
    static func details(title: String, author: String) async -> BookDetails {
        async let ol = openLibrary(title: title, author: author)
        async let au = audible(title: title, author: author)
        let o = await ol
        let a = await au
        return BookDetails(
            pageCount: o?.pages,
            firstPublished: o?.year,
            coverURL: o?.cover ?? a?.cover,
            audioMinutes: a?.minutes
        )
    }

    // MARK: Open Library

    private struct OLResponse: Decodable { let docs: [OLDoc] }
    private struct OLDoc: Decodable {
        let cover_i: Int?
        let first_publish_year: Int?
        let number_of_pages_median: Int?
    }

    private static func openLibrary(title: String, author: String) async -> (pages: Int?, year: Int?, cover: String?)? {
        var c = URLComponents(string: "https://openlibrary.org/search.json")!
        var items = [
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "limit", value: "5"),
            URLQueryItem(name: "fields", value: "cover_i,first_publish_year,number_of_pages_median"),
        ]
        if !author.isEmpty { items.append(URLQueryItem(name: "author", value: author)) }
        c.queryItems = items
        guard let url = c.url,
              let response: OLResponse = await getJSON(url),
              let best = response.docs.first else { return nil }
        let coverID = best.cover_i ?? response.docs.prefix(3).compactMap(\.cover_i).first
        return (best.number_of_pages_median,
                best.first_publish_year,
                coverID.map { "https://covers.openlibrary.org/b/id/\($0)-L.jpg" })
    }

    // MARK: Audible catalog

    private struct AudResponse: Decodable { let products: [AudProduct]? }
    private struct AudProduct: Decodable {
        let title: String?
        let runtime_length_min: Int?
        let product_images: [String: String]?
    }

    private static func audible(title: String, author: String) async -> (minutes: Int?, cover: String?)? {
        var c = URLComponents(string: "https://api.audible.com/1.0/catalog/products")!
        var items = [
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "num_results", value: "5"),
            URLQueryItem(name: "products_sort_by", value: "Relevance"),
            URLQueryItem(name: "response_groups", value: "media,product_attrs"),
            URLQueryItem(name: "image_sizes", value: "500"),
        ]
        if !author.isEmpty { items.append(URLQueryItem(name: "author", value: author)) }
        c.queryItems = items
        guard let url = c.url,
              let response: AudResponse = await getJSON(url),
              let products = response.products else { return nil }

        // Only trust a result whose title matches, so we don't pick up
        // summaries or study guides.
        let wanted = Book.key(title)
        guard let match = products.first(where: { Book.key($0.title ?? "") == wanted })
                ?? products.first(where: { Book.key($0.title ?? "").hasPrefix(wanted) }) else { return nil }
        return (match.runtime_length_min, match.product_images?["500"])
    }

    // MARK: Helper

    private static func getJSON<T: Decodable>(_ url: URL) async -> T? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("BookShelf/1.0 (personal reading app)", forHTTPHeaderField: "User-Agent")
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(T.self, from: result.0)
    }
}
