import SwiftUI
import UniformTypeIdentifiers

struct SyncView: View {
    @EnvironmentObject var store: LibraryStore
    @State private var confirmReset = false
    @State private var showCSVImporter = false

    private var anyBusy: Bool {
        store.isSyncing || store.isSyncingAudible || store.isSyncingLibbyAccount
            || store.isFetchingDetails || store.isCheckingLibby
    }

    var body: some View {
        Form {
            Section {
                Button {
                    Task { await store.syncAll() }
                } label: {
                    HStack {
                        Label("Sync everything", systemImage: "arrow.triangle.2.circlepath")
                        if anyBusy { Spacer(); ProgressView() }
                    }
                }
                .disabled(anyBusy)
            } footer: {
                Text("Updates Goodreads, Audible and Libby, then fills in covers, details and library availability. Also runs each time the app opens.")
            }

            // MARK: Audible
            Section {
                if store.audibleConnected {
                    Label("Signed in", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Button(store.isSyncingAudible ? "Syncing…" : "Sync Audible now") {
                        Task { await store.syncAudible() }
                    }
                    .disabled(store.isSyncingAudible)
                    Button("Sign out of Audible", role: .destructive) { store.disconnectAudible() }
                } else {
                    Button("Sign in to Audible") { store.startAudibleLogin() }
                }
                if !store.audibleStatus.isEmpty {
                    Text(store.audibleStatus).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("Audible")
            } footer: {
                Text("You sign in on Amazon's own page. The app then reads your library, listening progress and wishlist. It shows up in your Amazon devices as \"Audible for iPhone\".")
            }

            // MARK: Libby
            Section {
                if store.libbyConnected {
                    Label("Linked", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Button(store.isSyncingLibbyAccount ? "Syncing…" : "Sync loans and holds") {
                        Task { await store.syncLibbyAccount() }
                    }
                    .disabled(store.isSyncingLibbyAccount)
                    Button("Unlink Libby", role: .destructive) { store.disconnectLibby() }
                } else if let pairing = store.libbyPairing {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Enter this code in the Libby app:").font(.subheadline)
                        Text(pairing.display)
                            .font(.system(size: 40, weight: .bold, design: .monospaced))
                            .textSelection(.enabled)
                        Text("In Libby: Menu → Copy To Another Device → Enter Setup Code. Keep this screen open; it links automatically, and the code refreshes if it expires.")
                            .font(.footnote).foregroundStyle(.secondary)
                        HStack {
                            ProgressView()
                            Text("Waiting for Libby…").font(.footnote).foregroundStyle(.secondary)
                            Spacer()
                            Button("Cancel") { store.cancelLibbyPairing() }
                        }
                    }
                    .padding(.vertical, 4)
                } else {
                    Button("Link Libby") { store.startLibbyPairing() }
                }
                if !store.libbyAccountStatus.isEmpty {
                    Text(store.libbyAccountStatus).font(.footnote).foregroundStyle(.secondary)
                }
                TextField("Library code (filled in automatically)", text: $store.libbyLibraryKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button(store.isCheckingLibby ? "Checking…" : "Check wait times now") {
                    Task { await store.checkLibby(force: true) }
                }
                .disabled(store.isCheckingLibby || store.libbyLibraryKey.isEmpty)
                if !store.libbyStatus.isEmpty {
                    Text(store.libbyStatus).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("Libby")
            } footer: {
                Text("Tap Link Libby to get a code, then enter it in the Libby app under Menu → Copy To Another Device → Enter Setup Code. Wait times are checked for every book you haven't read, owned or not.")
            }

            // MARK: Goodreads
            Section {
                TextField("Your Goodreads profile link or user ID", text: $store.goodreadsUserID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button(store.isSyncing ? "Syncing…" : "Sync Goodreads now") {
                    Task { await store.syncGoodreads() }
                }
                .disabled(store.isSyncing)
                if !store.syncStatus.isEmpty {
                    Text(store.syncStatus).font(.footnote).foregroundStyle(.secondary)
                }
                Button("Import full Goodreads history…") { showCSVImporter = true }
                if !store.goodreadsImportStatus.isEmpty {
                    Text(store.goodreadsImportStatus).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("Goodreads")
            } footer: {
                Text("Sync reads your shelves (newest 100 per shelf). For everything, export your library from Goodreads (My Books → Import and export → Export Library), save the file to Files, and import it here.")
            }

            // MARK: Details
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

            // MARK: Claude
            Section {
                SecureField("Claude API key (sk-ant-…)", text: $store.claudeKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Claude")
            } footer: {
                Text("Powers the Claude tab using Claude Haiku 5.5. Create a key at platform.claude.com. Max, Ultra and Team plans include monthly API credits you can link there. Stored in your device's keychain.")
            }

            Section("Checks") {
                NavigationLink("Not on Goodreads (\(store.list(.missingFromGoodreads).count))") {
                    BookListView(title: "Not on Goodreads", filter: .missingFromGoodreads)
                }
            }

            Section {
                Button("Reset library", role: .destructive) { confirmReset = true }
            }
        }
        .navigationTitle("Accounts")
        .sheet(item: $store.audibleLogin) { session in
            AudibleLoginSheet(session: session,
                              onCode: { code in Task { await store.finishAudibleLogin(code: code) } },
                              onCancel: { store.audibleLogin = nil })
        }
        .fileImporter(isPresented: $showCSVImporter,
                      allowedContentTypes: [.commaSeparatedText, .plainText, .data]) { result in
            if case .success(let url) = result { store.importGoodreadsCSV(from: url) }
        }
        .confirmationDialog("Clear your library on this device? Your accounts stay connected, so Sync everything will bring your books back.",
                            isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) { store.resetToSeed() }
        }
    }
}
