import SwiftUI

struct SuggestView: View {
    @EnvironmentObject var store: LibraryStore
    @State private var mood = ""

    private let quickMoods = ["Something short", "Funny", "Epic fantasy", "A classic", "Sci-fi", "Mystery", "Non-fiction", "Light and cozy"]

    var body: some View {
        List {
            if store.claudeKey.isEmpty {
                Section {
                    Text("Add your Claude API key in the Sync tab to get suggestions.")
                        .foregroundStyle(.secondary)
                }
            }

            Section("What are you in the mood for?") {
                TextField("e.g. something funny I can start tonight", text: $mood, axis: .vertical)
                    .lineLimit(1...4)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(quickMoods, id: \.self) { m in
                            Button(m) { mood = mood.isEmpty ? m : "\(mood), \(m.lowercased())" }
                                .buttonStyle(.bordered)
                                .font(.caption)
                        }
                    }
                }
                Button {
                    Task { await store.suggest(mood: mood) }
                } label: {
                    HStack {
                        if store.isSuggesting { ProgressView() }
                        Label(store.isSuggesting ? "Thinking…" : "Suggest my next book", systemImage: "sparkles")
                    }
                }
                .disabled(store.isSuggesting || store.claudeKey.isEmpty)
                if let error = store.suggestError {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
                if store.libbyLibraryKey.isEmpty {
                    Text("Tip: add your library in Sync so suggestions can favor books available on Libby right now.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }

            ForEach(store.picks) { pick in
                Section { PickRow(pick: pick) }
            }
        }
    }
}

struct PickRow: View {
    @EnvironmentObject var store: LibraryStore
    let pick: ClaudeClient.Pick

    var body: some View {
        let match = store.book(matching: pick.title)
        HStack(alignment: .top, spacing: 12) {
            CoverView(url: match?.coverURL, width: 64)
            VStack(alignment: .leading, spacing: 6) {
                Text(pick.title).font(.headline)
                Text(pick.author).font(.subheadline).foregroundStyle(.secondary)
                if let m = match {
                    if !m.detailLine.isEmpty {
                        Text(m.detailLine).font(.caption).foregroundStyle(.secondary)
                    }
                    BadgeRow(book: m)
                } else {
                    Badge(text: "New to your library", color: .teal)
                }
                Text(pick.reason).font(.callout)
                let queued = match?.queuePosition != nil
                Button(queued ? "In Read Next" : "Add to Read Next") { store.addToQueue(pick) }
                    .buttonStyle(.borderedProminent)
                    .disabled(queued)
            }
        }
        .padding(.vertical, 4)
    }
}
