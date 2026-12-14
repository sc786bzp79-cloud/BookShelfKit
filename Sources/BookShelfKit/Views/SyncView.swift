import SwiftUI

struct SyncView: View {
    @EnvironmentObject var store: LibraryStore
    @State private var confirmReset = false

    var body: some View {
        Form {
            Section("Goodreads") {
                TextField("Goodreads user ID", text: $store.goodreadsUserID)
                    .keyboardType(.numberPad)
                Button(store.isSyncing ? "Syncing…" : "Sync Goodreads now") {
                    Task { await store.syncGoodreads() }
                }
                .disabled(store.isSyncing)
                if !store.syncStatus.isEmpty {
                    Text(store.syncStatus).font(.footnote).foregroundStyle(.secondary)
                }
            }

            Section {
                TextField("Library code, e.g. lapl", text: $store.libbyLibraryKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button(store.isCheckingLibby ? "Checking…" : "Check Libby availability now") {
                    Task { await store.checkLibby(force: true) }
                }
                .disabled(store.isCheckingLibby || store.libbyLibraryKey.isEmpty)
                if !store.libbyStatus.isEmpty {
                    Text(store.libbyStatus).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("Libby")
            } footer: {
                Text("Find your library code in Libby: open your library, tap Share Library, and look at the link: libbyapp.com/library/CODE.")
            }

            Section {
                Button(store.isFetchingDetails ? "Getting details…" : "Get missing details") {
                    Task { await store.fetchDetails() }
                }
                .disabled(store.isFetchingDetails)
                Button("Refresh details for all books") {
                    Task { await store.fetchDetails(force: true) }
                }
                .disabled(store.isFetchingDetails)
                if !store.detailsStatus.isEmpty {
                    Text(store.detailsStatus).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("Covers and details")
            } footer: {
                Text("Covers, page counts and first-published years come from Open Library; audiobook lengths from Audible's catalog.")
            }

            Section {
                SecureField("Claude API key (sk-ant-…)", text: $store.claudeKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Claude")
            } footer: {
                Text("Powers the Claude tab using Claude Haiku 5.5. Create a key at platform.claude.com. Max, Ultra and Team plans include monthly API credits you can link there. The key is stored in your device's keychain.")
            }

            Section("Checks") {
                NavigationLink("Not on Goodreads (\(store.list(.missingFromGoodreads).count))") {
                    BookListView(title: "Not on Goodreads", filter: .missingFromGoodreads)
                }
            }

            Section {
                Button("Reset to starter data", role: .destructive) { confirmReset = true }
            }
        }
        .navigationTitle("Sync")
        .confirmationDialog("Replace your library with the starter data? Your Read Next list and fetched details will be cleared.",
                            isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) { store.resetToSeed() }
        }
    }
}
