import Foundation

/// A CSV file: its columns in file order and its rows by column name. Columns the app doesn't know
/// are kept as they are.
public struct Table: Equatable, Sendable {
    public var columns: [String]
    public var rows: [[String: String]]

    public init(columns: [String] = [], rows: [[String: String]] = []) {
        self.columns = columns
        self.rows = rows
    }

    /// Parses RFC 4180 CSV: comma-separated, fields with commas, quotes or line breaks in double quotes.
    /// A byte order mark at the start, as Excel and Numbers write, is ignored.
    public init(csv text: String) {
        var records: [[String]] = []
        var record: [String] = []
        var field = ""
        var quoted = false
        let chars = Array(text.hasPrefix("\u{FEFF}") ? text.dropFirst() : Substring(text))
        var i = 0
        while i < chars.count {
            let c = chars[i]
            i += 1
            if quoted {
                if c != "\"" {
                    field.append(c)
                } else if i < chars.count, chars[i] == "\"" {
                    field.append("\"")
                    i += 1
                } else {
                    quoted = false
                }
                continue
            }
            switch c {
            case "\"": quoted = true
            case ",": record.append(field); field = ""
            case "\n", "\r\n", "\r":
                record.append(field); field = ""
                records.append(record); record = []
            default: field.append(c)
            }
        }
        if !field.isEmpty || !record.isEmpty { record.append(field); records.append(record) }
        records.removeAll { $0 == [""] }

        let columns = records.first?.map { $0.trimmingCharacters(in: .whitespaces) } ?? []
        self.columns = columns
        rows = records.dropFirst().map { values in
            var row: [String: String] = [:]
            for (column, value) in zip(columns, values) { row[column] = value }
            return row
        }
    }

    public var csv: String {
        func quote(_ s: String) -> String {
            s.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) || s.hasPrefix(" ") || s.hasSuffix(" ")
                ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
        }
        let lines = [columns.map(quote).joined(separator: ",")]
            + rows.map { row in columns.map { quote(row[$0] ?? "") }.joined(separator: ",") }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Adds columns that are missing, before a trailing `show` column if there is one.
    public mutating func ensureColumns(_ wanted: [String]) {
        for column in wanted where !columns.contains(column) {
            if let show = columns.firstIndex(of: "show"), column != "show" {
                columns.insert(column, at: show)
            } else {
                columns.append(column)
            }
        }
    }
}
