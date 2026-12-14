import SwiftUI

struct BookDetailView: View {
    @EnvironmentObject var store: LibraryStore
    let bookID: UUID

    var body: some View {
        if let book = store.book(withID: bookID) {
            List {
                Section {
                    VStack(spacing: 12) {
                        CoverView(url: book.coverURL, width: 160)
                            .shadow(radius: 6)
                        Text(book.title).font(.title2.bold()).multilineTextAlignment(.center)
                        Text(book.author).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }

                Section("Details") {
                    if let y = book.firstPublished { LabeledContent("First published", value: String(y)) }
                    if let p = book.pageCount { LabeledContent("Pages", value: "\(p)") }
                    if let m = book.audioMinutes { LabeledContent("Audiobook length", value: Book.formatMinutes(m)) }
                    if book.detailLine.isEmpty {
                        Text(book.detailsCheckedAt == nil ? "Looking up details…" : "No details found.")
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Where to get it") {
                    LabeledContent("Audible", value: book.audible == .owned ? "Owned" : book.audible == .wishlist ? "On wishlist" : "Not owned")
                    if store.libbyLibraryKey.isEmpty {
                        Text("Add your library in the Sync tab to see Libby availability.").foregroundStyle(.secondary)
                    } else if book.libbyCheckedAt == nil {
                        Text("Checking Libby…").foregroundStyle(.secondary)
                    } else {
                        LabeledContent("Libby audiobook", value: book.libbyAudiobook.map(describe) ?? "Not in catalog")
                        LabeledContent("Libby ebook", value: book.libbyEbook.map(describe) ?? "Not in catalog")
                    }
                    LabeledContent("Goodreads", value: book.goodreads?.label ?? "Not on Goodreads")
                }

                Section {
                    QueueButton(book: book)
                }
            }
            .navigationTitle(book.title)
            .navigationBarTitleDisplayMode(.inline)
        } else {
            Text("Book not found")
        }
    }

    private func describe(_ a: LibbyAvailability) -> String {
        var s = a.summary
        if !a.available, let h = a.holds { s += " (\(h) holds" + (a.copies.map { ", \($0) copies" } ?? "") + ")" }
        return s
    }
}
