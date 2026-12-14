import Foundation
import SwiftUI

@MainActor
final class LibraryStore: ObservableObject {
    @Published var books: [Book] = [] {
        didSet { save() }
    }

    // Settings
    @Published var goodreadsUserID: String = UserDefaults.standard.string(forKey: "grUserID") ?? "" {
        didSet { UserDefaults.standard.set(goodreadsUserID, forKey: "grUserID") }
    }
    @Published var libbyLibraryKey: String = UserDefaults.standard.string(forKey: "libbyKey") ?? "" {
        didSet { UserDefaults.standard.set(libbyLibraryKey, forKey: "libbyKey") }
    }
    @Published var claudeKey: String = Keychain.load("claudeAPIKey") ?? "" {
        didSet { Keychain.save(claudeKey, for: "claudeAPIKey") }
    }

    // Status
    @Published var isSyncing = false
    @Published var syncStatus = ""
    @Published var isFetchingDetails = false
    @Published var detailsStatus = ""
    @Published var isCheckingLibby = false
    @Published var libbyStatus = ""
    @Published var isSuggesting = false
    @Published var suggestError: String?
    @Published var picks: [ClaudeClient.Pick] = []

    private let fileURL = FileManager.default
        .urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("library.json")

    private let starter: StarterLibrary

    init(starter: StarterLibrary) {
        self.starter = starter
        if UserDefaults.standard.string(forKey: "grUserID") == nil, !starter.goodreadsUserID.isEmpty {
            goodreadsUserID = starter.goodreadsUserID
        }
        load()
        if books.isEmpty {
            books = starter.makeBooks()
            save()
        }
    }

    // MARK: Lists

    func list(_ filter: BookFilter, search: String = "") -> [Book] {
        let s = search.trimmingCharacters(in: .whitespaces).lowercased()
        let matching = books
            .filter { filter.includes($0) }
            .filter { s.isEmpty || $0.title.lowercased().contains(s) || $0.author.lowercased().contains(s) }
        if filter == .read {
            // Most recently read first
            return matching.sorted { ($0.shelfRank ?? .max) < ($1.shelfRank ?? .max) }
        }
        return matching.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    func book(withID id: UUID) -> Book? {
        books.first { $0.id == id }
    }

    func book(matching title: String) -> Book? {
        let k = Book.key(title)
        return books.first { Book.key($0.title) == k }
    }

    // MARK: Read Next queue

    var queue: [Book] {
        books.filter { $0.queuePosition != nil }
            .sorted { ($0.queuePosition ?? 0) < ($1.queuePosition ?? 0) }
    }

    func toggleQueue(_ book: Book) {
        var ids = queue.map(\.id)
        if let i = ids.firstIndex(of: book.id) { ids.remove(at: i) } else { ids.append(book.id) }
        renumber(ids)
    }

    func moveQueue(from source: IndexSet, to destination: Int) {
        var ids = queue.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        renumber(ids)
    }

    func removeFromQueue(at offsets: IndexSet) {
        var ids = queue.map(\.id)
        ids.remove(atOffsets: offsets)
        renumber(ids)
    }

    private func renumber(_ ids: [UUID]) {
        var updated = books
        for i in updated.indices {
            updated[i].queuePosition = ids.firstIndex(of: updated[i].id)
        }
        books = updated
    }

    func resetToSeed() {
        books = starter.makeBooks()
        syncStatus = ""
        picks = []
    }

    // MARK: Goodreads sync

    func syncGoodreads() async {
        guard !isSyncing else { return }
        guard !goodreadsUserID.trimmingCharacters(in: .whitespaces).isEmpty else {
            syncStatus = "Enter your Goodreads user ID first. It's the number in your profile link: goodreads.com/user/show/NUMBER-name."
            return
        }
        isSyncing = true
        syncStatus = "Syncing…"
        var updated = books
        var report: [String] = []

        // Order matters: a book on both Read and Currently Reading ends up as Reading.
        for shelf in [GoodreadsShelf.toRead, .read, .currentlyReading] {
            do {
                let items = try await GoodreadsClient.fetchShelf(userID: goodreadsUserID, shelf: shelf)
                if items.isEmpty {
                    report.append("\(shelf.label): no books found")
                    continue
                }
                // Under 100 means we have the whole shelf, so books no longer on it can come off.
                if items.count < 100 {
                    let keys = Set(items.map { Book.key($0.title) })
                    for i in updated.indices where updated[i].goodreads == shelf && !keys.contains(Book.key(updated[i].title)) {
                        updated[i].goodreads = nil
                    }
                }
                for (rank, item) in items.enumerated() {
                    Book.upsert(title: item.title, author: item.author, into: &updated) {
                        $0.goodreads = shelf
                        $0.shelfRank = rank
                    }
                }
                report.append("\(shelf.label): \(items.count) books")
            } catch {
                let reason = (error as? URLError)?.code == .badServerResponse
                    ? "Goodreads didn't recognize that user ID"
                    : error.localizedDescription
                report.append("\(shelf.label): failed (\(reason))")
            }
        }

        books = updated
        isSyncing = false
        report.append("Last sync: \(Date().formatted(date: .abbreviated, time: .shortened))")
        syncStatus = report.joined(separator: "\n")

        await fetchDetails()
        await checkLibby()
    }

    // MARK: Book details (covers, pages, length, year)

    func fetchDetails(force: Bool = false) async {
        guard !isFetchingDetails else { return }
        let todo = books
            .filter { force || $0.detailsCheckedAt == nil }
            .map { (id: $0.id, title: $0.searchTitle, author: $0.firstAuthor) }
        guard !todo.isEmpty else { detailsStatus = "All books have details."; return }

        isFetchingDetails = true
        var done = 0
        for start in stride(from: 0, to: todo.count, by: 6) {
            let chunk = Array(todo[start..<min(start + 6, todo.count)])
            let results = await withTaskGroup(of: (UUID, BookDetails).self, returning: [(UUID, BookDetails)].self) { group in
                for item in chunk {
                    group.addTask { (item.id, await MetadataClient.details(title: item.title, author: item.author)) }
                }
                var out: [(UUID, BookDetails)] = []
                for await r in group { out.append(r) }
                return out
            }
            var updated = books
            for (id, d) in results {
                guard let i = updated.firstIndex(where: { $0.id == id }) else { continue }
                updated[i].pageCount = d.pageCount ?? updated[i].pageCount
                updated[i].firstPublished = d.firstPublished ?? updated[i].firstPublished
                updated[i].coverURL = d.coverURL ?? updated[i].coverURL
                updated[i].audioMinutes = d.audioMinutes ?? updated[i].audioMinutes
                updated[i].detailsCheckedAt = Date()
            }
            books = updated
            done += chunk.count
            detailsStatus = "Getting details… \(done) of \(todo.count)"
        }
        isFetchingDetails = false
        detailsStatus = "Details updated for \(todo.count) books."
    }

    // MARK: Libby availability

    /// Checks every book you haven't read yet. Skips books checked in the last 12 hours unless forced.
    func checkLibby(force: Bool = false) async {
        guard !isCheckingLibby, !libbyLibraryKey.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let cutoff = Date().addingTimeInterval(-12 * 3600)
        let todo = books
            .filter { $0.goodreads != .read }
            .filter { force || ($0.libbyCheckedAt ?? .distantPast) < cutoff }
            .map { (id: $0.id, title: $0.searchTitle, author: $0.firstAuthor) }
        guard !todo.isEmpty else { libbyStatus = "Libby is up to date."; return }

        isCheckingLibby = true
        let key = libbyLibraryKey
        var done = 0
        var failures = 0
        for start in stride(from: 0, to: todo.count, by: 4) {
            let chunk = Array(todo[start..<min(start + 4, todo.count)])
            let results = await withTaskGroup(of: (UUID, LibbyResult?).self, returning: [(UUID, LibbyResult?)].self) { group in
                for item in chunk {
                    group.addTask { (item.id, await LibbyClient.check(libraryKey: key, title: item.title, author: item.author)) }
                }
                var out: [(UUID, LibbyResult?)] = []
                for await r in group { out.append(r) }
                return out
            }
            var updated = books
            for (id, result) in results {
                guard let i = updated.firstIndex(where: { $0.id == id }) else { continue }
                guard let r = result else { failures += 1; continue }
                updated[i].libbyAudiobook = r.audiobook
                updated[i].libbyEbook = r.ebook
                updated[i].libbyCheckedAt = Date()
            }
            books = updated
            done += chunk.count
            libbyStatus = "Checking Libby… \(done) of \(todo.count)"
        }
        isCheckingLibby = false
        libbyStatus = failures == todo.count
            ? "Couldn't reach your library. Check the library code."
            : "Checked \(todo.count - failures) books at \(key)."
    }

    // MARK: Claude suggestions

    func suggest(mood: String) async {
        guard !claudeKey.isEmpty, !isSuggesting else { return }
        isSuggesting = true
        suggestError = nil
        do {
            picks = try await ClaudeClient.suggest(apiKey: claudeKey, prompt: suggestionPrompt(mood: mood))
        } catch {
            suggestError = error.localizedDescription
        }
        isSuggesting = false
    }

    func suggestionPrompt(mood: String) -> String {
        func line(_ b: Book) -> String {
            var s = "- \(b.title) by \(b.author)"
            let details = b.detailLine
            if !details.isEmpty { s += " (\(details))" }
            let availability = b.availabilityNote
            if !availability.isEmpty { s += " [\(availability)]" }
            return s
        }

        let read = list(.read)
        let recent = read.prefix(15).map(line).joined(separator: "\n")
        let earlier = read.dropFirst(15).map(\.title).joined(separator: "; ")
        let reading = books.filter { $0.goodreads == .currentlyReading }.map(line).joined(separator: "\n")
        let candidates = books
            .filter { $0.goodreads != .read && $0.goodreads != .currentlyReading }
            .filter { $0.audible != nil || $0.goodreads == .toRead || $0.queuePosition != nil }
            .sorted { ($0.canStartNow ? 0 : 1) < ($1.canStartNow ? 0 : 1) }
            .map(line).joined(separator: "\n")
        let moodText = mood.trimmingCharacters(in: .whitespacesAndNewlines)

        return """
        What I'm in the mood for: \(moodText.isEmpty ? "no preference, surprise me" : moodText)

        Availability matters: prefer books I can start today (owned on Audible, or "Available now" on Libby). \
        Only suggest a book with a library wait if it fits my mood much better, and mention the wait in the reason.

        Most recently read (newest first):
        \(recent)

        Read earlier: \(earlier)

        Currently reading:
        \(reading.isEmpty ? "(nothing)" : reading)

        Candidates (my library and wishlist, with availability):
        \(candidates)
        """
    }

    /// Adds a suggested book to Read Next, adding it to the library first if it's new.
    func addToQueue(_ pick: ClaudeClient.Pick) {
        if book(matching: pick.title) == nil {
            var updated = books
            Book.upsert(title: pick.title, author: pick.author, into: &updated) { _ in }
            books = updated
        }
        if let b = book(matching: pick.title), b.queuePosition == nil {
            toggleQueue(b)
        }
        Task {
            await fetchDetails()
            await checkLibby()
        }
    }

    // MARK: Check a list (chat)

    @Published var chat: [ChatTurn] = []
    @Published var isAnalyzing = false
    @Published var chatError: String?

    func clearChat() {
        chat = []
        chatError = nil
    }

    /// Sends a message (text, a link, and/or a photo) and adds Claude's verdict to the chat.
    func sendToChat(text: String, image: Data?) async {
        guard !claudeKey.isEmpty, !isAnalyzing else { return }
        isAnalyzing = true
        chatError = nil

        var turn = ChatTurn(isUser: true, text: text.trimmingCharacters(in: .whitespacesAndNewlines))
        if let image { turn.imageData = ImagePrep.jpeg(image) }
        if let url = LinkFetcher.firstURL(in: text) {
            guard let page = await LinkFetcher.fetchText(url) else {
                chatError = "Couldn't open that link. Paste the list itself or a screenshot instead."
                isAnalyzing = false
                return
            }
            turn.attachedLinkText = page
        }
        chat.append(turn)

        do {
            let raw = try await ClaudeClient.send(apiKey: claudeKey,
                                                  system: ClaudeClient.listSystemPrompt + "\n\n" + readerProfile(),
                                                  messages: apiMessages(),
                                                  maxTokens: 4000)
            let reply = try ClaudeClient.decodeJSON(ListReply.self, from: raw)
            chat.append(ChatTurn(isUser: false, text: reply.message, reply: reply, rawReply: raw))
        } catch {
            chatError = error.localizedDescription
            chat.removeLast() // drop the unanswered message so it can be resent
        }
        isAnalyzing = false
    }

    private func apiMessages() -> [[String: Any]] {
        chat.map { turn -> [String: Any] in
            guard turn.isUser else {
                return ["role": "assistant", "content": turn.rawReply ?? turn.text]
            }
            var content: [[String: Any]] = []
            if let image = turn.imageData {
                content.append([
                    "type": "image",
                    "source": ["type": "base64", "media_type": "image/jpeg", "data": image.base64EncodedString()],
                ])
            }
            var text = turn.text.isEmpty ? "Here's a list of books. Which would I like?" : turn.text
            if let page = turn.attachedLinkText {
                text += "\n\nContent of the linked page:\n\(page)"
            }
            content.append(["type": "text", "text": text])
            return ["role": "user", "content": content]
        }
    }

    private func readerProfile() -> String {
        let read = list(.read)
        let recent = read.prefix(20).map { "- \($0.title) by \($0.author)" }.joined(separator: "\n")
        let allRead = read.map(\.title).joined(separator: "; ")
        let reading = books.filter { $0.goodreads == .currentlyReading }.map(\.title).joined(separator: "; ")
        let lists = books.filter { $0.goodreads != .read && ($0.isWishlisted || $0.audible == .owned) }
            .map(\.title).joined(separator: "; ")
        return """
        About the reader:
        Recently read (newest first):
        \(recent)

        Everything they've read: \(allRead)

        Currently reading: \(reading.isEmpty ? "nothing" : reading)

        Already owned or on their wishlists: \(lists)
        """
    }

    func status(of pick: ListPick) -> PickStatus {
        guard let b = book(matching: pick.title) else {
            return pick.alreadyRead == true ? .read : .new
        }
        if b.goodreads == .read { return .read }
        if b.audible == .owned { return .owned }
        if b.isWishlisted || b.goodreads == .currentlyReading || b.queuePosition != nil { return .onLists }
        return .new
    }

    /// Adds books to this app's wishlist. Returns how many were actually added.
    @discardableResult
    func addToWishlist(_ picks: [ListPick]) -> Int {
        var updated = books
        var added = 0
        for pick in picks where status(of: pick) == .new {
            Book.upsert(title: pick.title, author: pick.author, into: &updated) { $0.appWishlist = true }
            added += 1
        }
        guard added > 0 else { return 0 }
        books = updated
        Task {
            await fetchDetails()
            await checkLibby()
        }
        return added
    }

    // MARK: Saving

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let saved = try? JSONDecoder().decode([Book].self, from: data) else { return }
        books = saved
    }

    private func save() {
        if let data = try? JSONEncoder().encode(books) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
