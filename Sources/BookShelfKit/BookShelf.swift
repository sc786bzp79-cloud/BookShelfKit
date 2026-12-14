import SwiftUI

/// Entry points for the app that uses this package.
///
/// Your app passes in its own starter data, so personal details
/// (Goodreads ID, reading lists) live in your project, not in this package.
public enum BookShelf {
    /// Call once at launch: keeps downloaded covers on disk so lists scroll smoothly.
    public static func configure() {
        URLCache.shared = URLCache(memoryCapacity: 50_000_000, diskCapacity: 300_000_000, directory: nil)
    }
}

/// The whole app UI. Put this in your app's WindowGroup.
public struct BookShelfRootView: View {
    private let starter: StarterLibrary

    public init(starter: StarterLibrary = StarterLibrary()) {
        self.starter = starter
    }

    public var body: some View {
        ContentView(starter: starter)
    }
}

/// Books to load the first time the app runs (or after "Reset to starter data").
/// Each entry is (title, author).
public struct StarterLibrary: Sendable {
    public var goodreadsUserID: String
    public var goodreadsToRead: [(String, String)]
    public var goodreadsRead: [(String, String)]
    public var goodreadsReading: [(String, String)]
    public var audibleOwned: [(String, String)]
    public var audibleWishlist: [(String, String)]

    public init(goodreadsUserID: String = "",
                goodreadsToRead: [(String, String)] = [],
                goodreadsRead: [(String, String)] = [],
                goodreadsReading: [(String, String)] = [],
                audibleOwned: [(String, String)] = [],
                audibleWishlist: [(String, String)] = []) {
        self.goodreadsUserID = goodreadsUserID
        self.goodreadsToRead = goodreadsToRead
        self.goodreadsRead = goodreadsRead
        self.goodreadsReading = goodreadsReading
        self.audibleOwned = audibleOwned
        self.audibleWishlist = audibleWishlist
    }

    /// Lists are newest first, matching Goodreads' "date added" order.
    func makeBooks() -> [Book] {
        var books: [Book] = []
        for (rank, (t, a)) in goodreadsToRead.enumerated() {
            Book.upsert(title: t, author: a, into: &books) { $0.goodreads = .toRead; $0.shelfRank = rank }
        }
        for (rank, (t, a)) in goodreadsRead.enumerated() {
            Book.upsert(title: t, author: a, into: &books) { $0.goodreads = .read; $0.shelfRank = rank }
        }
        for (t, a) in goodreadsReading {
            Book.upsert(title: t, author: a, into: &books) { $0.goodreads = .currentlyReading }
        }
        for (t, a) in audibleOwned {
            Book.upsert(title: t, author: a, into: &books) { $0.audible = .owned }
        }
        for (t, a) in audibleWishlist {
            Book.upsert(title: t, author: a, into: &books) { if $0.audible == nil { $0.audible = .wishlist } }
        }
        return books
    }
}
