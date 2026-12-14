import Foundation

enum GoodreadsShelf: String, Codable, CaseIterable {
    case toRead = "to-read"
    case currentlyReading = "currently-reading"
    case read = "read"

    var label: String {
        switch self {
        case .toRead: return "Want to Read"
        case .currentlyReading: return "Reading"
        case .read: return "Read"
        }
    }
}

enum AudibleStatus: String, Codable {
    case owned
    case wishlist
}

struct Book: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var author: String
    var goodreads: GoodreadsShelf? = nil
    var audible: AudibleStatus? = nil
    /// Position in the Read Next queue; nil when the book isn't queued.
    var queuePosition: Int? = nil
    /// Where Goodreads lists the book on its shelf; 0 = most recently added.
    var shelfRank: Int? = nil

    // Details from Open Library and Audible's catalog
    var pageCount: Int? = nil
    var audioMinutes: Int? = nil
    var firstPublished: Int? = nil
    var coverURL: String? = nil
    var detailsCheckedAt: Date? = nil

    // Availability at your library (Libby)
    var libbyAudiobook: LibbyAvailability? = nil
    var libbyEbook: LibbyAvailability? = nil
    var libbyCheckedAt: Date? = nil

    /// Added to the wishlist inside this app (e.g. from a list Claude checked).
    var appWishlist: Bool? = nil

    // From your Audible account
    var audibleASIN: String? = nil
    var audibleFinished: Bool? = nil
    var audibleProgress: Double? = nil

    // From your Libby account: "loan" or "hold"
    var libbyShelf: String? = nil
    var libbyHoldReady: Bool? = nil
    var libbyHoldPosition: Int? = nil
    var libbyHoldWaitDays: Int? = nil
}

extension Book {
    /// Normalized title used to match the same book across services,
    /// e.g. "Some Title (Anniversary Edition)" == "Some Title".
    static func key(_ title: String) -> String {
        var t = title.lowercased()
        for separator in [":", " (", ", or,"] {
            if let r = t.range(of: separator) { t = String(t[..<r.lowerBound]) }
        }
        t = t.replacingOccurrences(of: "&", with: " and ")
        let cleaned = t.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        t = String(cleaned).split(separator: " ").joined(separator: " ")
        if t.hasPrefix("the ") { t.removeFirst(4) }
        return t
    }

    /// Updates the matching book, or adds a new one if none matches.
    static func upsert(title: String, author: String, into books: inout [Book], change: (inout Book) -> Void) {
        let k = key(title)
        if let i = books.firstIndex(where: { key($0.title) == k }) {
            if books[i].author.isEmpty { books[i].author = author }
            change(&books[i])
        } else {
            var book = Book(title: title, author: author)
            change(&book)
            books.append(book)
        }
    }

    /// Title without edition notes or subtitle, for searching other services.
    var searchTitle: String {
        var t = title
        for separator in [" (", ":", ", or,"] {
            if let r = t.range(of: separator) { t = String(t[..<r.lowerBound]) }
        }
        return t.trimmingCharacters(in: .whitespaces)
    }

    var firstAuthor: String {
        var a = author
        for separator in [" and ", ", "] {
            if let r = a.range(of: separator) { a = String(a[..<r.lowerBound]) }
        }
        return a.trimmingCharacters(in: .whitespaces)
    }

    static func formatMinutes(_ minutes: Int) -> String {
        "\(minutes / 60)h \(minutes % 60)m"
    }

    /// e.g. "1989 · 416 pages · 13h 29m"
    var detailLine: String {
        var parts: [String] = []
        if let y = firstPublished { parts.append(String(y)) }
        if let p = pageCount { parts.append("\(p) pages") }
        if let m = audioMinutes { parts.append(Book.formatMinutes(m)) }
        return parts.joined(separator: " · ")
    }

    /// On any wishlist: Audible, Goodreads Want to Read, or this app's own.
    var isWishlisted: Bool {
        audible == .wishlist || goodreads == .toRead || appWishlist == true
    }

    /// True when you could start it today: you own it, or Libby has it available now.
    var canStartNow: Bool {
        audible == .owned || libbyShelf == "loan" || libbyHoldReady == true
            || libbyAudiobook?.available == true || libbyEbook?.available == true
    }

    var isRead: Bool { goodreads == .read || audibleFinished == true }

    /// Short availability description for Claude's prompt.
    var availabilityNote: String {
        var parts: [String] = []
        if audible == .owned { parts.append("owned on Audible") }
        if libbyShelf == "loan" { parts.append("borrowed on Libby now") }
        if libbyShelf == "hold" { parts.append(libbyHoldReady == true ? "Libby hold ready to borrow" : "on hold at Libby") }
        if let a = libbyAudiobook { parts.append("Libby audiobook: \(a.summary)") }
        if let e = libbyEbook { parts.append("Libby ebook: \(e.summary)") }
        if libbyCheckedAt != nil && libbyAudiobook == nil && libbyEbook == nil { parts.append("not at library") }
        return parts.joined(separator: "; ")
    }
}

enum BookFilter: Equatable {
    case have, wishlist, read, missingFromGoodreads

    func includes(_ b: Book) -> Bool {
        switch self {
        case .have:
            return !b.isRead && (b.goodreads == .currentlyReading || b.audible == .owned || b.libbyShelf == "loan")
        case .wishlist:
            // Includes books you already own, so the list can show that you own them.
            return !b.isRead
                && b.goodreads != .currentlyReading
                && (b.isWishlisted || b.libbyShelf == "hold")
        case .read:
            return b.isRead
        case .missingFromGoodreads:
            return b.goodreads == nil
        }
    }
}

/// Which wishlist a book comes from, for filtering the Wishlist tab.
enum WishlistSource: String, CaseIterable, Identifiable {
    case all = "All"
    case audible = "Audible"
    case goodreads = "Goodreads"
    case app = "This app"

    var id: String { rawValue }

    func includes(_ b: Book) -> Bool {
        switch self {
        case .all: return true
        case .audible: return b.audible == .wishlist
        case .goodreads: return b.goodreads == .toRead
        case .app: return b.appWishlist == true
        }
    }
}
