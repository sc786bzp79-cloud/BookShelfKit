import SwiftUI

struct ContentView: View {
    @StateObject private var store: LibraryStore

    init(starter: StarterLibrary) {
        _store = StateObject(wrappedValue: LibraryStore(starter: starter))
    }

    var body: some View {
        TabView {
            NavigationStack { ClaudeView() }
                .tabItem { Label("Claude", systemImage: "sparkles") }
            NavigationStack { ReadNextView() }
                .tabItem { Label("Read Next", systemImage: "list.number") }
            NavigationStack { BookListView(title: "Wishlist", filter: .wishlist) }
                .tabItem { Label("Wishlist", systemImage: "heart") }
            NavigationStack { BookListView(title: "Have", filter: .have) }
                .tabItem { Label("Have", systemImage: "books.vertical") }
            NavigationStack { BookListView(title: "Read", filter: .read) }
                .tabItem { Label("Read", systemImage: "checkmark.circle") }
            NavigationStack { SyncView() }
                .tabItem { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }
        }
        .environmentObject(store)
        .task {
            // Fill in anything missing each time the app opens.
            await store.fetchDetails()
            await store.checkLibby()
        }
    }
}
