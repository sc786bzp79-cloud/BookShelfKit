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
        guard !goodreadsNumericID.isEmpty else {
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
                let items = try await GoodreadsClient.fetchShelf(userID: goodreadsNumericID, shelf: shelf)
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
            .filter { !$0.isRead }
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
            .filter { !$0.isRead && $0.goodreads != .currentlyReading }
            .filter { $0.audible != nil || $0.isWishlisted || $0.libbyShelf != nil || $0.queuePosition != nil }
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
            checkLibby(for: reply.books ?? [])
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
        let lists = books.filter { !$0.isRead && ($0.isWishlisted || $0.audible == .owned || $0.libbyShelf != nil) }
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
        if b.isRead { return .read }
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

    // MARK: Account connections

    /// Accepts either the number or a whole profile link like goodreads.com/user/show/12345-name.
    var goodreadsNumericID: String {
        guard let r = goodreadsUserID.range(of: "[0-9]+", options: .regularExpression) else { return "" }
        return String(goodreadsUserID[r])
    }

    @Published var audibleConnected = AudibleAuth.isSignedIn
    @Published var audibleLogin: AudibleAuth.LoginSession?
    @Published var isSyncingAudible = false
    @Published var audibleStatus = ""

    @Published var libbyConnected = LibbyAccount.isConnected
    @Published var isSyncingLibbyAccount = false
    @Published var libbyAccountStatus = ""

    @Published var goodreadsImportStatus = ""

    func startAudibleLogin() {
        audibleLogin = AudibleAuth.startLogin()
    }

    func finishAudibleLogin(code: String) async {
        guard let session = audibleLogin else { return }
        audibleLogin = nil
        audibleStatus = "Signing in…"
        do {
            try await AudibleAuth.register(code: code, session: session)
            audibleConnected = true
            await syncAudible()
        } catch {
            audibleStatus = error.localizedDescription
        }
    }

    func disconnectAudible() {
        AudibleAuth.signOut()
        audibleConnected = false
        audibleStatus = "Signed out. You can also remove \"Audible for iPhone\" from your Amazon devices list."
    }

    func syncAudible() async {
        guard audibleConnected, !isSyncingAudible else { return }
        isSyncingAudible = true
        audibleStatus = "Syncing Audible…"
        do {
            async let lib = AudibleClient.library()
            async let wish = AudibleClient.wishlist()
            let (library, wishlist) = try await (lib, wish)

            var updated = books
            let ownedASINs = Set(library.map(\.asin))
            for item in library {
                Book.upsert(title: item.title, author: item.author, into: &updated) {
                    $0.audible = .owned
                    $0.audibleASIN = item.asin
                    $0.audibleFinished = item.isFinished
                    $0.audibleProgress = item.percentComplete
                    if $0.audioMinutes == nil { $0.audioMinutes = item.minutes }
                    if $0.coverURL == nil { $0.coverURL = item.cover }
                }
            }
            // The wishlist comes back complete, so anything no longer on it comes off.
            let wishKeys = Set(wishlist.map { Book.key($0.title) })
            for i in updated.indices where updated[i].audible == .wishlist && !wishKeys.contains(Book.key(updated[i].title)) {
                updated[i].audible = nil
            }
            for item in wishlist where !ownedASINs.contains(item.asin) {
                Book.upsert(title: item.title, author: item.author, into: &updated) {
                    if $0.audible != .owned { $0.audible = .wishlist }
                    $0.audibleASIN = item.asin
                    if $0.audioMinutes == nil { $0.audioMinutes = item.minutes }
                    if $0.coverURL == nil { $0.coverURL = item.cover }
                }
            }
            books = updated
            audibleStatus = "\(library.count) in your library, \(wishlist.count) on your wishlist. Synced \(Date().formatted(date: .omitted, time: .shortened))."
        } catch {
            audibleStatus = error.localizedDescription
        }
        isSyncingAudible = false
    }

    @Published var libbyPairing: LibbyAccount.PairingCode?
    private var pairingTask: Task<Void, Never>?

    /// Shows a code to enter in Libby, then waits (up to 5 minutes) for you to enter it.
    func startLibbyPairing() {
        pairingTask?.cancel()
        libbyAccountStatus = "Getting a code…"
        pairingTask = Task {
            do {
                var pairing = try await LibbyAccount.startPairing()
                libbyPairing = pairing
                libbyAccountStatus = ""
                let giveUp = Date().addingTimeInterval(300)
                while !Task.isCancelled && Date() < giveUp {
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                    if await LibbyAccount.checkPairing(pairing) {
                        libbyPairing = nil
                        libbyConnected = true
                        await syncLibbyAccount()
                        return
                    }
                    // Codes expire after about a minute; get a fresh one when needed.
                    if pairing.expires.timeIntervalSinceNow < 5 {
                        pairing = try await LibbyAccount.startPairing(identity: pairing.identity)
                        libbyPairing = pairing
                    }
                }
                if !Task.isCancelled {
                    libbyPairing = nil
                    libbyAccountStatus = "Timed out. Tap Link Libby to try again."
                }
            } catch {
                libbyPairing = nil
                libbyAccountStatus = error.localizedDescription
            }
        }
    }

    func cancelLibbyPairing() {
        pairingTask?.cancel()
        libbyPairing = nil
        libbyAccountStatus = ""
    }

    func disconnectLibby() {
        LibbyAccount.disconnect()
        libbyConnected = false
        libbyAccountStatus = "Disconnected."
    }

    func syncLibbyAccount() async {
        guard libbyConnected, !isSyncingLibbyAccount else { return }
        isSyncingLibbyAccount = true
        do {
            let shelf = try await LibbyAccount.sync()
            if libbyLibraryKey.isEmpty, let key = shelf.libraryKeys.first {
                libbyLibraryKey = key
            }
            var updated = books
            // Loans and holds come back complete, so clear the old ones first.
            for i in updated.indices where updated[i].libbyShelf != nil {
                updated[i].libbyShelf = nil
                updated[i].libbyHoldReady = nil
                updated[i].libbyHoldPosition = nil
                updated[i].libbyHoldWaitDays = nil
            }
            for loan in shelf.loans {
                Book.upsert(title: loan.title, author: loan.author, into: &updated) { $0.libbyShelf = "loan" }
            }
            for hold in shelf.holds {
                Book.upsert(title: hold.title, author: hold.author, into: &updated) {
                    if $0.libbyShelf != "loan" {
                        $0.libbyShelf = "hold"
                        $0.libbyHoldReady = hold.isReady
                        $0.libbyHoldPosition = hold.holdPosition
                        $0.libbyHoldWaitDays = hold.waitDays
                    }
                }
            }
            books = updated
            libbyAccountStatus = "\(shelf.loans.count) loans, \(shelf.holds.count) holds. Synced \(Date().formatted(date: .omitted, time: .shortened))."
        } catch {
            libbyAccountStatus = error.localizedDescription
        }
        isSyncingLibbyAccount = false
    }

    func importGoodreadsCSV(from url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            goodreadsImportStatus = "Couldn't open that file."
            return
        }
        let rows = GoodreadsCSV.parse(String(decoding: data, as: UTF8.self))
        guard !rows.isEmpty else {
            goodreadsImportStatus = "That doesn't look like a Goodreads export."
            return
        }
        var updated = books
        for shelf in GoodreadsShelf.allCases {
            let onShelf = rows.filter { $0.shelf == shelf }.sorted { $0.sortDate > $1.sortDate }
            for (rank, row) in onShelf.enumerated() {
                Book.upsert(title: row.title, author: row.author, into: &updated) {
                    $0.goodreads = shelf
                    $0.shelfRank = rank
                    if $0.pageCount == nil { $0.pageCount = row.pages }
                    if $0.firstPublished == nil { $0.firstPublished = row.year }
                }
            }
        }
        books = updated
        goodreadsImportStatus = "Imported \(rows.count) books from Goodreads."
        Task {
            await fetchDetails()
            await checkLibby()
        }
    }

    /// Syncs every connected account, then fills in details and library availability.
    func syncAll() async {
        if !goodreadsNumericID.isEmpty { await syncGoodreads() }
        await syncAudible()
        await syncLibbyAccount()
        await fetchDetails()
        await checkLibby()
    }

    // MARK: Libby wait times for books Claude found in a list

    @Published var pickLibby: [String: LibbyResult] = [:]

    private func checkLibby(for picks: [ListPick]) {
        let key = libbyLibraryKey
        guard !key.isEmpty else { return }
        let todo = picks.filter { pickLibby[$0.id] == nil }
        Task {
            for start in stride(from: 0, to: todo.count, by: 4) {
                let chunk = Array(todo[start..<min(start + 4, todo.count)])
                let results = await withTaskGroup(of: (String, LibbyResult?).self, returning: [(String, LibbyResult?)].self) { group in
                    for pick in chunk {
                        let title = pick.title
                        let author = pick.author
                        let id = pick.id
                        group.addTask { (id, await LibbyClient.check(libraryKey: key, title: title, author: author)) }
                    }
                    var out: [(String, LibbyResult?)] = []
                    for await r in group { out.append(r) }
                    return out
                }
                for (id, r) in results {
                    pickLibby[id] = r ?? LibbyResult(audiobook: nil, ebook: nil)
                }
            }
        }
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
