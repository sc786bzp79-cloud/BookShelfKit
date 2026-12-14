import SwiftUI

struct BookRow: View {
    let book: Book
    var showAvailability = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            CoverView(url: book.coverURL, width: 48)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(book.title).font(.headline)
                    if book.queuePosition != nil {
                        Image(systemName: "bookmark.fill").foregroundStyle(.blue)
                    }
                }
                if !book.author.isEmpty {
                    Text(book.author).font(.subheadline).foregroundStyle(.secondary)
                }
                if !book.detailLine.isEmpty {
                    Text(book.detailLine).font(.caption).foregroundStyle(.secondary)
                }
                BadgeRow(book: book, showAvailability: showAvailability)
            }
        }
        .padding(.vertical, 2)
    }
}

struct BadgeRow: View {
    let book: Book
    var showAvailability = true

    var body: some View {
        // Wraps onto a second line on narrow screens.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { badges }
            VStack(alignment: .leading, spacing: 4) { badges }
        }
    }

    @ViewBuilder private var badges: some View {
        ForEach(Array(book.badges(showAvailability: showAvailability).enumerated()), id: \.offset) { _, badge in
            Badge(text: badge.0, color: badge.1)
        }
    }
}

struct Badge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}

struct CoverView: View {
    let url: String?
    var width: CGFloat = 48

    var body: some View {
        Group {
            if let s = url, let u = URL(string: s) {
                AsyncImage(url: u) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: width, height: width * 1.5)
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(Color.secondary.opacity(0.15))
            .overlay(Image(systemName: "book.closed").foregroundStyle(.secondary))
    }
}

extension Book {
    func badges(showAvailability: Bool) -> [(String, Color)] {
        var out: [(String, Color)] = []
        switch audible {
        case .owned: out.append(("Own on Audible", .purple))
        case .wishlist: out.append(("Audible wishlist", Color.purple.opacity(0.7)))
        case nil: break
        }
        if libbyShelf == "loan" {
            out.append(("Libby loan", .green))
        } else if libbyShelf == "hold" {
            if libbyHoldReady == true {
                out.append(("Libby hold ready", .green))
            } else {
                var text = "Libby hold"
                if let p = libbyHoldPosition { text += " #\(p)" }
                if let d = libbyHoldWaitDays, d > 0 { text += d >= 7 ? " · ~\(Int((Double(d) / 7).rounded())) wk" : " · ~\(d) days" }
                out.append((text, .orange))
            }
        }
        if let p = audibleProgress, audible == .owned, p > 0, audibleFinished != true {
            out.append(("\(Int(p))% listened", .purple))
        }
        if appWishlist == true {
            out.append(("App wishlist", .teal))
        }
        if showAvailability {
            if let a = libbyAudiobook {
                out.append(("Libby audio: \(a.summary)", a.available ? Color.green : Color.orange))
            }
            if let e = libbyEbook {
                out.append(("Libby ebook: \(e.summary)", e.available ? Color.green : Color.orange))
            }
            if libbyCheckedAt != nil && libbyAudiobook == nil && libbyEbook == nil {
                out.append(("Not on Libby", .gray))
            }
        }
        if let shelf = goodreads {
            out.append((shelf.label, .brown))
        } else {
            out.append(("Not on Goodreads", .orange))
        }
        return out
    }
}
