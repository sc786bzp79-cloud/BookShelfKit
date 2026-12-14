import SwiftUI
import PhotosUI
import UIKit

/// The Claude tab: "Suggest next" and "Check a list".
struct ClaudeView: View {
    @State private var mode = 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("Mode", selection: $mode) {
                Text("Suggest next").tag(0)
                Text("Check a list").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)

            if mode == 0 { SuggestView() } else { ListCheckView() }
        }
        .navigationTitle("Claude")
    }
}

struct ListCheckView: View {
    @EnvironmentObject var store: LibraryStore
    @State private var input = ""
    @State private var photoItem: PhotosPickerItem?
    @State private var imageData: Data?

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                List {
                    if store.claudeKey.isEmpty {
                        Text("Add your Claude API key in the Accounts tab to use this.")
                            .foregroundStyle(.secondary)
                    } else if store.chat.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Found a list of books?").font(.headline)
                            Text("Paste the list, paste a link (Reddit threads work), or attach a screenshot or photo. Claude will tell you which ones you'd like, based on what you've read, and you can add them to your wishlist.")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }

                    ForEach(store.chat) { turn in
                        Group {
                            if turn.isUser { UserBubble(turn: turn) } else { ReplyView(turn: turn) }
                        }
                        .id(turn.id)
                    }

                    if store.isAnalyzing {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Reading the list…").foregroundStyle(.secondary)
                        }
                        .id("loading")
                    }
                    if let error = store.chatError {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                }
                .onChange(of: store.chat.count) { _, _ in
                    if let last = store.chat.last {
                        withAnimation { proxy.scrollTo(last.id, anchor: .top) }
                    }
                }
            }
            composer
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("New chat") { store.clearChat() }
                    .disabled(store.chat.isEmpty)
            }
        }
    }

    private var canSend: Bool {
        !store.isAnalyzing && !store.claudeKey.isEmpty
            && (!input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || imageData != nil)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let data = imageData, let ui = UIImage(data: data) {
                HStack(alignment: .top) {
                    Image(uiImage: ui)
                        .resizable().scaledToFit()
                        .frame(height: 70)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    Button {
                        imageData = nil
                        photoItem = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                }
            }
            HStack(alignment: .bottom, spacing: 10) {
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Image(systemName: "photo.on.rectangle").font(.title3)
                }
                TextField("Paste a list or link, or ask a question", text: $input, axis: .vertical)
                    .lineLimit(1...6)
                    .textFieldStyle(.roundedBorder)
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill").font(.title)
                }
                .disabled(!canSend)
            }
        }
        .padding()
        .background(.bar)
        .onChange(of: photoItem) { _, item in
            Task { imageData = try? await item?.loadTransferable(type: Data.self) }
        }
    }

    private func send() {
        let text = input
        let image = imageData
        Task {
            await store.sendToChat(text: text, image: image)
            if store.chatError == nil {
                input = ""
                imageData = nil
                photoItem = nil
            }
        }
    }
}

struct UserBubble: View {
    let turn: ChatTurn

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if let data = turn.imageData, let ui = UIImage(data: data) {
                Image(uiImage: ui)
                    .resizable().scaledToFit()
                    .frame(maxHeight: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            if !turn.text.isEmpty {
                Text(turn.text)
                    .lineLimit(8)
                    .padding(10)
                    .background(Color.blue.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
            }
            if turn.attachedLinkText != nil {
                Label("Read the linked page", systemImage: "link")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

struct ReplyView: View {
    @EnvironmentObject var store: LibraryStore
    let turn: ChatTurn
    @State private var selected: Set<String> = []
    @State private var addedMessage: String?

    var body: some View {
        let books = turn.reply?.books ?? []
        let newBooks = books.filter { store.status(of: $0) == .new }
        VStack(alignment: .leading, spacing: 12) {
            Text(turn.text)

            ForEach(books) { pick in
                PickCheckRow(pick: pick,
                             status: store.status(of: pick),
                             libby: store.pickLibby[pick.id],
                             isSelected: selected.contains(pick.id)) {
                    if selected.contains(pick.id) { selected.remove(pick.id) } else { selected.insert(pick.id) }
                }
            }

            if !books.isEmpty {
                HStack {
                    Button("Add selected (\(selected.count))") {
                        add(books.filter { selected.contains($0.id) })
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(selected.isEmpty)

                    Button("Add all new (\(newBooks.count))") { add(newBooks) }
                        .buttonStyle(.bordered)
                        .disabled(newBooks.isEmpty)
                }
                if let message = addedMessage {
                    Text(message).font(.footnote).foregroundStyle(.green)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func add(_ picks: [ListPick]) {
        let n = store.addToWishlist(picks)
        addedMessage = n == 0 ? "Those are already in your library." : "Added \(n) to your wishlist."
        selected = []
    }
}

struct PickCheckRow: View {
    let pick: ListPick
    let status: PickStatus
    var libby: LibbyResult? = nil
    let isSelected: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: status.canAdd ? (isSelected ? "checkmark.circle.fill" : "circle") : "minus.circle")
                    .font(.title3)
                    .foregroundStyle(status.canAdd ? Color.blue : Color.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(pick.title).font(.subheadline.bold())
                        Spacer()
                        ScoreBadge(score: pick.score)
                    }
                    Text(pick.author).font(.caption).foregroundStyle(.secondary)
                    Text(pick.reason).font(.caption)
                    HStack(spacing: 6) {
                        if status != .new {
                            Badge(text: status.label, color: .gray)
                        }
                        if let libby {
                            if let a = libby.audiobook {
                                Badge(text: "Libby audio: \(a.summary)", color: a.available ? Color.green : Color.orange)
                            }
                            if let e = libby.ebook {
                                Badge(text: "Libby ebook: \(e.summary)", color: e.available ? Color.green : Color.orange)
                            }
                            if libby.audiobook == nil && libby.ebook == nil {
                                Badge(text: "Not on Libby", color: .gray)
                            }
                        }
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.primary)
        .disabled(!status.canAdd)
    }
}

struct ScoreBadge: View {
    let score: Double

    var body: some View {
        let s = Int(score.rounded())
        let color: Color = s >= 8 ? .green : s >= 6 ? .orange : .gray
        Text("\(s)/10")
            .font(.caption.bold())
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}
