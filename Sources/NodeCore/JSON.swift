import Foundation

/// Any JSON value. Commands from agents arrive as JSON objects and are read leniently: a number
/// sent as a string still counts as a number, a list sent as "a, b" still counts as a list.
public enum JSON: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([String: JSON])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let d = try? c.decode(Double.self) { self = .number(d) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSON].self) { self = .array(a) }
        else if let o = try? c.decode([String: JSON].self) { self = .object(o) }
        else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "not JSON") }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let d):
            if d.isFinite, d == d.rounded(), abs(d) < 9e15 { try c.encode(Int64(d)) } else if d.isFinite { try c.encode(d) } else { try c.encodeNil() }
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    // MARK: Reading

    public subscript(key: String) -> JSON? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    /// The first of several keys that is present and not null.
    public func first(_ keys: String...) -> JSON? {
        for k in keys { if let v = self[k], v != .null { return v } }
        return nil
    }

    public var isNull: Bool { self == .null }

    /// Text for strings, numbers and booleans.
    public var text: String? {
        switch self {
        case .string(let s): return s
        case .number(let d): return d == d.rounded() && abs(d) < 1e15 ? String(Int64(d)) : String(d)
        case .bool(let b): return b ? "true" : "false"
        default: return nil
        }
    }

    public var double: Double? {
        switch self {
        case .number(let d): return d
        case .string(let s): return Double(s.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }

    public var int: Int? {
        guard let d = double, d.isFinite, abs(d) < 1e12 else { return nil }
        return Int(d)
    }

    public var bool: Bool? {
        switch self {
        case .bool(let b): return b
        case .number(let d): return d != 0
        case .string(let s):
            switch s.lowercased().trimmingCharacters(in: .whitespaces) {
            case "true", "yes", "1", "on", "y": return true
            case "false", "no", "0", "off", "n", "": return false
            default: return nil
            }
        default: return nil
        }
    }

    public var array: [JSON]? {
        if case .array(let a) = self { return a }
        return nil
    }

    public var object: [String: JSON]? {
        if case .object(let o) = self { return o }
        return nil
    }

    /// A list of strings from ["a", "b"] or "a, b".
    public var strings: [String]? {
        switch self {
        case .array(let a): return a.compactMap(\.text).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        case .string(let s): return s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        case .number: return text.map { [$0] }
        default: return nil
        }
    }

    /// A list of objects, however it came: [{…}, {…}], a single {…}, or either one written out as text.
    public var items: [JSON]? {
        switch self {
        case .array(let a): return a
        case .object: return [self]
        case .string(let s):
            guard let j = try? JSON.parse(s), j.array != nil || j.object != nil else { return nil }
            return j.items
        default: return nil
        }
    }

    /// Like `strings`, but a blank keeps its place: in a table's headings ["", "MR-1"] is two columns.
    public var cells: [String]? {
        switch self {
        case .array(let a): return a.map { ($0.text ?? "").trimmingCharacters(in: .whitespaces) }
        case .string(let s): return Export.parseCSV(s).first ?? []
        case .number: return text.map { [$0] }
        default: return nil
        }
    }

    // MARK: Converting

    public static func parse(_ data: Data) throws -> JSON {
        try JSONDecoder().decode(JSON.self, from: data)
    }

    public static func parse(_ text: String) throws -> JSON {
        try parse(Data(text.utf8))
    }

    public func data(pretty: Bool = false) -> Data {
        let e = JSONEncoder()
        e.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        return (try? e.encode(self)) ?? Data("null".utf8)
    }

    public func string(pretty: Bool = false) -> String {
        String(decoding: data(pretty: pretty), as: UTF8.self)
    }

    /// Any Encodable value as JSON.
    public static func from<T: Encodable>(_ value: T) -> JSON {
        let e = JSONEncoder()
        guard let d = try? e.encode(value), let j = try? JSON.parse(d) else { return .null }
        return j
    }

    /// Decodes this JSON into a Decodable type.
    public func decode<T: Decodable>(_ type: T.Type) throws -> T {
        try JSONDecoder().decode(type, from: data())
    }
}

extension JSON: ExpressibleByStringLiteral, ExpressibleByStringInterpolation, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral,
    ExpressibleByBooleanLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral, ExpressibleByNilLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(floatLiteral value: Double) { self = .number(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(arrayLiteral elements: JSON...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSON)...) {
        var o: [String: JSON] = [:]
        for (k, v) in elements { o[k] = v }
        self = .object(o)
    }
    public init(nilLiteral: ()) { self = .null }
}

public extension JSON {
    static func str(_ s: String?) -> JSON { s.map(JSON.string) ?? .null }
    static func num(_ d: Double?) -> JSON { d.map(JSON.number) ?? .null }
    static func num(_ i: Int) -> JSON { .number(Double(i)) }
    static func list(_ items: [String]) -> JSON { .array(items.map(JSON.string)) }
}
