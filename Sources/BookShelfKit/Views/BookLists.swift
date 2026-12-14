import SwiftUI

struct BookListView: View {
    @EnvironmentObject var store: LibraryStore
    let title: String
    let filter: BookFilter
    @State private var search = ""
    @State private var onlyStartNow = false
    @State private var source: WishlistSource = .all

    var body: some View {
        let books = store.list(filter, search: search)
            .filter { !onlyStartNow || $0.canStartNow }
            .filter { filter != .wishlist || source.includes($0) }
        List {
            if filter == .wishlist {
                Picker("Wishlist", selection: $source) {
                    ForEach(WishlistSource.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Only books I can start now", isOn: $onlyStartNow)
            }
            if store.books.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No books yet").font(.headline)
                    Text("Open the Accounts tab to sign in to Audible, link Libby and add your Goodreads profile. Your books will appear here.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
            ForEach(books) { book in
                NavigationLink {
                    BookDetailView(bookID: book.id)
                } label: {
                    BookRow(book: book, showAvailability: filter == .wishlist || filter == .have)
                }
                .swipeActions { QueueButton(book: book) }
                .contextMenu { QueueButton(book: book) }
            }
        }
        .searchable(text: $search)
        .navigationTitle("\(title) (\(books.count))")
    }
}

struct ReadNextView: View {
    @EnvironmentObject var store: LibraryStore

    var body: some View {
        List {
            if store.queue.isEmpty {
                Text("Swipe left on any book and tap Read Next, or add one from Suggest.")
                    .foregroundStyle(.secondary)
            }
            ForEach(store.queue) { book in
                NavigationLink {
                    BookDetailView(bookID: book.id)
                } label: {
                    BookRow(book: book, showAvailability: true)
                }
            }
            .onMove { from, to in store.moveQueue(from: from, to: to) }
            .onDelete { offsets in store.removeFromQueue(at: offsets) }
        }
        .navigationTitle("Read Next")
        .toolbar { EditButton() }
    }
}

struct QueueButton: View {
    @EnvironmentObject var store: LibraryStore
    let book: Book

    var body: some View {
        let queued = book.queuePosition != nil
        Button {
            store.toggleQueue(book)
        } label: {
            Label(queued ? "Remove from Read Next" : "Read Next",
                  systemImage: queued ? "text.badge.minus" : "text.badge.plus")
        }
        .tint(queued ? Color.gray : Color.blue)
    }
}
