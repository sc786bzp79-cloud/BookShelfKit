import Foundation

/// Reads the file from Goodreads → My Books → Import and export → Export Library.
enum GoodreadsCSV {
    struct Row {
        let title: String
        let author: String
        let shelf: GoodreadsShelf
        let pages: Int?
        let year: Int?
        let sortDate: String // yyyy/MM/dd, newest sorts first
    }

    static func parse(_ text: String) -> [Row] {
        let rows = csvRows(text)
        guard let header = rows.first else { return [] }
        func col(_ name: String) -> Int? { header.firstIndex(of: name) }
        guard let iTitle = col("Title"), let iShelf = col("Exclusive Shelf") else { return [] }
        let iAuthor = col("Author")
        let iPages = col("Number of Pages")
        let iOrigYear = col("Original Publication Year")
        let iYear = col("Year Published")
        let iRead = col("Date Read")
        let iAdded = col("Date Added")

        func value(_ row: [String], _ i: Int?) -> String {
            guard let i, i < row.count else { return "" }
            return row[i].trimmingCharacters(in: .whitespaces)
        }

        return rows.dropFirst().compactMap { row in
            let title = value(row, iTitle)
            guard !title.isEmpty, let shelf = GoodreadsShelf(rawValue: value(row, iShelf)) else { return nil }
            let read = value(row, iRead)
            return Row(title: title,
                       author: value(row, iAuthor),
                       shelf: shelf,
                       pages: Int(value(row, iPages)),
                       year: Int(value(row, iOrigYear)) ?? Int(value(row, iYear)),
                       sortDate: read.isEmpty ? value(row, iAdded) : read)
        }
    }

    /// A small CSV reader that handles quoted fields with commas, quotes and line breaks.
    private static func csvRows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var chars = Array(text)
        if chars.first == "\u{FEFF}" { chars.removeFirst() }
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" { field.append("\""); i += 1 } else { inQuotes = false }
                } else {
                    field.append(c)
                }
            } else {
                switch c {
                case "\"": inQuotes = true
                case ",": row.append(field); field = ""
                case "\n", "\r\n":
                    row.append(field); field = ""
                    rows.append(row); row = []
                case "\r": break
                default: field.append(c)
                }
            }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }
}
