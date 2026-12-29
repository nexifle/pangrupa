// Pangrupa — a small dynamic JSON tree.
//
// Used wherever a payload is open-ended (message metadata, journal extras,
// tool/event payloads) so the store never needs a schema migration and the UI
// can read arbitrary extra fields.

import Foundation

/// A dynamic JSON value: object, array, string, number, bool or null.
///
/// `number` is always a `Double`; integer literals convert losslessly up to
/// 2^53. Booleans decode before numbers, so `true`/`false` never collapse into
/// `1`/`0` (verified against the strict Swift 6 Foundation decoder).
public enum JSONValue: Equatable, Sendable {
    case object([String: JSONValue])
    case array([JSONValue])
    case string(String)
    case number(Double)
    case bool(Bool)
    case null

    // MARK: Convenience

    /// The value as an object, or nil.
    public var objectValue: [String: JSONValue]? {
        if case .object(let o) = self { return o }
        return nil
    }

    /// The value as an array, or nil.
    public var arrayValue: [JSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    /// The value as a string, or nil.
    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    /// The value as a number, or nil.
    public var doubleValue: Double? {
        if case .number(let n) = self { return n }
        return nil
    }

    /// The value as a bool, or nil.
    public var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    /// The value as an integer, or nil (truncating fractional numbers).
    public var intValue: Int? {
        if case .number(let n) = self, n.isFinite {
            if n > Double(Int.max) { return Int.max }
            if n < Double(Int.min) { return Int.min }
            return Int(n)
        }
        return nil
    }

    /// True for `.null`.
    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    /// Member lookup for objects.
    public subscript(key: String) -> JSONValue? {
        get {
            if case .object(let o) = self { return o[key] }
            return nil
        }
        set {
            if let newValue {
                if case .object(var o) = self {
                    o[key] = newValue
                    self = .object(o)
                } else {
                    self = .object([key: newValue])
                }
            } else if case .object(var o) = self {
                o.removeValue(forKey: key)
                self = .object(o)
            }
        }
    }

    /// Indexed lookup for arrays.
    public subscript(index: Int) -> JSONValue? {
        get {
            if case .array(let a) = self, index >= 0, index < a.count { return a[index] }
            return nil
        }
        set {
            guard case .array(var a) = self, index >= 0, index < a.count else { return }
            if let newValue {
                a[index] = newValue
            } else {
                a.remove(at: index)
            }
            self = .array(a)
        }
    }
}

// MARK: - Literals

extension JSONValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral,
    ExpressibleByFloatLiteral, ExpressibleByBooleanLiteral, ExpressibleByArrayLiteral,
    ExpressibleByDictionaryLiteral
{
    public init(stringLiteral value: String) { self = .string(value) }

    public init(integerLiteral value: Int) { self = .number(Double(value)) }

    public init(floatLiteral value: Double) { self = .number(value) }

    public init(booleanLiteral value: Bool) { self = .bool(value) }

    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }

    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        var o: [String: JSONValue] = [:]
        for (k, v) in elements { o[k] = v }
        self = .object(o)
    }
}

// MARK: - Codable

extension JSONValue: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
            return
        }
        if let b = try? c.decode(Bool.self) {
            self = .bool(b)
            return
        }
        if let n = try? c.decode(Double.self) {
            self = .number(n)
            return
        }
        if let s = try? c.decode(String.self) {
            self = .string(s)
            return
        }
        if let a = try? c.decode([JSONValue].self) {
            self = .array(a)
            return
        }
        if let o = try? c.decode([String: JSONValue].self) {
            self = .object(o)
            return
        }
        throw DecodingError.dataCorruptedError(
            in: c, debugDescription: "value is not valid JSON")
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n):
            if n.isFinite, n == n.rounded(), abs(n) < 9_007_199_254_740_992 {
                // Encode whole numbers as integers so they stay readable in JSON.
                try c.encode(Int64(n))
            } else {
                try c.encode(n)
            }
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
}

// MARK: - Encoding / decoding helpers

extension JSONValue {
    /// Parse JSON text (or data) into a `JSONValue`.
    public static func decode(from data: Data) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: data)
    }

    /// Parse JSON text into a `JSONValue`.
    public static func decode(from string: String) throws -> JSONValue {
        guard let data = string.data(using: .utf8) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: [], debugDescription: "invalid UTF-8"))
        }
        return try decode(from: data)
    }

    /// Serialise this value as JSON.
    public func encoded(pretty: Bool = false) -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            : [.sortedKeys, .withoutEscapingSlashes]
        if let data = try? enc.encode(self) { return data }
        return Data("null".utf8)
    }

    /// Serialise this value as compact JSON text.
    public func jsonString() -> String {
        String(decoding: encoded(), as: UTF8.self)
    }
}
