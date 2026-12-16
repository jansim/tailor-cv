import Foundation

/// A JSON value that keeps the order of object keys, so rewriting a project file only changes what
/// was edited and its git diff stays small. Unknown keys survive a round trip.
public enum JSON: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([(key: String, value: JSON)])

    public static func == (a: JSON, b: JSON) -> Bool {
        switch (a, b) {
        case (.null, .null): true
        case let (.bool(x), .bool(y)): x == y
        case let (.number(x), .number(y)): x == y
        case let (.string(x), .string(y)): x == y
        case let (.array(x), .array(y)): x == y
        case let (.object(x), .object(y)): x.map(\.key) == y.map(\.key) && x.map(\.value) == y.map(\.value)
        default: false
        }
    }

    public var string: String? { if case let .string(s) = self { s } else { nil } }
    public var bool: Bool? { if case let .bool(b) = self { b } else { nil } }
    public var array: [JSON]? { if case let .array(a) = self { a } else { nil } }
    public var object: [(key: String, value: JSON)]? { if case let .object(o) = self { o } else { nil } }

    /// An object's member; setting nil removes it, setting a new key appends it.
    public subscript(key: String) -> JSON? {
        get { object?.first { $0.key == key }?.value }
        set {
            guard case var .object(members) = self else { return }
            if let index = members.firstIndex(where: { $0.key == key }) {
                if let newValue { members[index].value = newValue } else { members.remove(at: index) }
            } else if let newValue {
                members.append((key, newValue))
            }
            self = .object(members)
        }
    }
}

// MARK: Parsing

public struct JSONError: Error, CustomStringConvertible {
    public let description: String
}

extension JSON {
    public init(parsing data: Data) throws {
        var parser = Parser(bytes: Array(data))
        self = try parser.value()
        parser.skipSpace()
        guard parser.index == parser.bytes.count else { throw parser.error("Unexpected text after the end") }
    }

    private struct Parser {
        let bytes: [UInt8]
        var index = 0

        func error(_ message: String) -> JSONError {
            let line = bytes[..<min(index, bytes.count)].filter { $0 == UInt8(ascii: "\n") }.count + 1
            return JSONError(description: "\(message) on line \(line)")
        }

        mutating func skipSpace() {
            while index < bytes.count, [0x20, 0x0A, 0x0D, 0x09].contains(bytes[index]) { index += 1 }
        }

        mutating func expect(_ literal: String) throws {
            let chars = Array(literal.utf8)
            guard bytes.count >= index + chars.count, Array(bytes[index..<index + chars.count]) == chars else {
                throw error("Expected \(literal)")
            }
            index += chars.count
        }

        mutating func value() throws -> JSON {
            skipSpace()
            guard index < bytes.count else { throw error("Unexpected end") }
            switch bytes[index] {
            case UInt8(ascii: "{"):
                index += 1
                var members: [(key: String, value: JSON)] = []
                skipSpace()
                if index < bytes.count, bytes[index] == UInt8(ascii: "}") { index += 1; return .object(members) }
                while true {
                    skipSpace()
                    let key = try string()
                    skipSpace()
                    try expect(":")
                    members.append((key, try value()))
                    skipSpace()
                    if index < bytes.count, bytes[index] == UInt8(ascii: ",") { index += 1; continue }
                    try expect("}")
                    return .object(members)
                }
            case UInt8(ascii: "["):
                index += 1
                var items: [JSON] = []
                skipSpace()
                if index < bytes.count, bytes[index] == UInt8(ascii: "]") { index += 1; return .array(items) }
                while true {
                    items.append(try value())
                    skipSpace()
                    if index < bytes.count, bytes[index] == UInt8(ascii: ",") { index += 1; continue }
                    try expect("]")
                    return .array(items)
                }
            case UInt8(ascii: "\""): return .string(try string())
            case UInt8(ascii: "t"): try expect("true"); return .bool(true)
            case UInt8(ascii: "f"): try expect("false"); return .bool(false)
            case UInt8(ascii: "n"): try expect("null"); return .null
            default:
                let start = index
                while index < bytes.count, "+-0123456789.eE".utf8.contains(bytes[index]) { index += 1 }
                guard let number = Double(String(decoding: bytes[start..<index], as: UTF8.self)) else {
                    throw error("Unexpected character")
                }
                return .number(number)
            }
        }

        /// A string literal; JSONSerialization decodes its escapes, including surrogate pairs.
        mutating func string() throws -> String {
            guard index < bytes.count, bytes[index] == UInt8(ascii: "\"") else { throw error("Expected a string") }
            let start = index
            index += 1
            while index < bytes.count, bytes[index] != UInt8(ascii: "\"") {
                index += bytes[index] == UInt8(ascii: "\\") ? 2 : 1
            }
            guard index < bytes.count else { throw error("Unterminated string") }
            index += 1
            let literal = Data(bytes[start..<index])
            guard let s = try? JSONSerialization.jsonObject(with: literal, options: .fragmentsAllowed) as? String else {
                throw error("Invalid string")
            }
            return s
        }
    }
}

// MARK: Writing

extension JSON {
    /// Pretty-printed with two spaces, like a hand-written file: objects and arrays that fit on one
    /// line (at most `inlineWidth` characters) and hold no objects or arrays themselves stay on one line.
    public func formatted(inlineWidth: Int = 100) -> String {
        format(indent: "", inlineWidth: inlineWidth) + "\n"
    }

    private var isScalar: Bool {
        switch self {
        case .array, .object: false
        default: true
        }
    }

    private func format(indent: String, inlineWidth: Int) -> String {
        switch self {
        case .null: return "null"
        case let .bool(b): return b ? "true" : "false"
        case let .number(n):
            return n == n.rounded() && abs(n) < 1e15 ? String(Int64(n)) : String(n)
        case let .string(s): return Self.quote(s)
        case let .array(items):
            if items.isEmpty { return "[]" }
            let parts = items.map { $0.format(indent: indent + "  ", inlineWidth: inlineWidth) }
            let inline = "[" + parts.joined(separator: ", ") + "]"
            if items.allSatisfy(\.isScalar), indent.count + inline.count <= inlineWidth { return inline }
            return "[\n" + parts.map { indent + "  " + $0 }.joined(separator: ",\n") + "\n" + indent + "]"
        case let .object(members):
            if members.isEmpty { return "{}" }
            let parts = members.map { Self.quote($0.key) + ": " + $0.value.format(indent: indent + "  ", inlineWidth: inlineWidth) }
            let inline = "{ " + parts.joined(separator: ", ") + " }"
            if members.allSatisfy(\.value.isScalar), indent.count + inline.count <= inlineWidth { return inline }
            return "{\n" + parts.map { indent + "  " + $0 }.joined(separator: ",\n") + "\n" + indent + "}"
        }
    }

    private static func quote(_ s: String) -> String {
        var out = "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case let c where c.value < 0x20: out += String(format: "\\u%04x", c.value)
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }
}
