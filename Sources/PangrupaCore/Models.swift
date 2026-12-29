// Pangrupa — the durable data model: sessions, chat messages, built models.

import Foundation
import PangrupaGeometry

/// UTC timestamps with microsecond precision, serialised as ISO8601.
///
/// The reference store truncates every timestamp to microseconds and writes
/// ISO8601 text; we do the same so the journal is human-readable and stable.
public enum Timestamps {
    /// Current UTC time truncated to microseconds.
    public static func now() -> Date {
        truncate(Date())
    }

    public static func truncate(_ date: Date) -> Date {
        let micros = (date.timeIntervalSince1970 * 1_000_000).rounded(.down)
        return Date(timeIntervalSince1970: micros / 1_000_000)
    }

    /// `2026-12-28T11:57:00.123456Z`
    public static func string(from date: Date) -> String {
        let micros = Int64((date.timeIntervalSince1970 * 1_000_000).rounded(.down))
        let secs = floorDiv(micros, 1_000_000)
        let micro = Int(micros - secs * 1_000_000)
        let days = floorDiv(secs, 86400)
        let rem = Int(secs - days * 86400)
        let (y, m, d) = civil(fromDays: days)
        let hour = rem / 3600
        let minute = (rem % 3600) / 60
        let second = rem % 60
        return String(
            format: "%04lld-%02d-%02dT%02d:%02d:%02d.%06dZ",
            y, m, d, hour, minute, second, micro)
    }

    /// Parse ISO8601 with or without fractional seconds and with `Z` or a
    /// numeric offset. Returns nil for malformed text.
    public static func date(from string: String) -> Date? {
        let s = string.trimmingCharacters(in: .whitespacesAndNewlines)
        let chars = Array(s.utf8)
        var i = 0
        func digits(_ n: Int) -> Int? {
            guard i + n <= chars.count else { return nil }
            var v = 0
            for k in 0..<n {
                let c = chars[i + k]
                guard c >= 48 && c <= 57 else { return nil }
                v = v * 10 + Int(c - 48)
            }
            i += n
            return v
        }
        func expect(_ ch: UInt8) -> Bool {
            guard i < chars.count, chars[i] == ch else { return false }
            i += 1
            return true
        }
        guard let year = digits(4), expect(45), let month = digits(2), expect(45),
            let day = digits(2)
        else { return nil }
        guard i < chars.count, chars[i] == 84 || chars[i] == 116 else { return nil }  // T
        i += 1
        guard let hour = digits(2), expect(58), let minute = digits(2), expect(58),
            let second = digits(2)
        else { return nil }
        var micro = 0
        if i < chars.count, chars[i] == 46 {  // .
            i += 1
            var count = 0
            var scale = 1
            var value = 0
            while i < chars.count, chars[i] >= 48, chars[i] <= 57 {
                if count < 6 {
                    value = value * 10 + Int(chars[i] - 48)
                    scale *= 10
                    count += 1
                }
                i += 1
            }
            if count == 0 { return nil }
            micro = value * (1_000_000 / scale)
        }
        var offsetSeconds = 0
        guard i < chars.count else { return nil }
        if chars[i] == 90 || chars[i] == 122 {  // Z
            i += 1
        } else if chars[i] == 43 || chars[i] == 45 {  // + or -
            let sign = chars[i] == 43 ? 1 : -1
            i += 1
            guard let oh = digits(2) else { return nil }
            if i < chars.count, chars[i] == 58 { i += 1 }
            guard let om = digits(2) else { return nil }
            offsetSeconds = sign * (oh * 3600 + om * 60)
        } else {
            return nil
        }
        guard i == chars.count else { return nil }
        let days = daysFromCivil(Int64(year), month, day)
        let secs = days * 86400 + Int64(hour * 3600 + minute * 60 + second) - Int64(offsetSeconds)
        return Date(timeIntervalSince1970: Double(secs) + Double(micro) / 1_000_000)
    }

    private static func floorDiv(_ a: Int64, _ b: Int64) -> Int64 {
        let q = a / b
        let r = a % b
        return (r != 0 && ((r < 0) != (b < 0))) ? q - 1 : q
    }

    /// Howard Hinnant's civil-from-days algorithm.
    private static func civil(fromDays z0: Int64) -> (Int64, Int, Int) {
        let z = z0 + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        var y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        if m <= 2 { y += 1 }
        return (y, Int(m), Int(d))
    }

    private static func daysFromCivil(_ y0: Int64, _ m: Int, _ d: Int) -> Int64 {
        let y = m <= 2 ? y0 - 1 : y0
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = Int64((m + 9) % 12)
        let doy = (153 * mp + 2) / 5 + Int64(d) - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146097 + doe - 719468
    }
}

/// Shared JSON coding configuration: snake_case keys, ISO8601 dates.
enum PangrupaJSON {
    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(Timestamps.string(from: date))
        }
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            let s = try c.decode(String.self)
            guard let date = Timestamps.date(from: s) else {
                throw DecodingError.dataCorruptedError(
                    in: c, debugDescription: "not an ISO8601 timestamp: \(s)")
            }
            return date
        }
        return d
    }()
}

// MARK: - Sessions

/// One chat thread ("part") owned by a user.
public struct PartSession: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var ownerID: String
    public var title: String
    public var insertedAt: Date
    public var updatedAt: Date

    public init(
        id: String, ownerID: String, title: String = "", insertedAt: Date = Timestamps.now(),
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.ownerID = ownerID
        self.title = title
        self.insertedAt = insertedAt
        self.updatedAt = updatedAt ?? insertedAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case ownerID = "owner_id"
        case title
        case insertedAt = "inserted_at"
        case updatedAt = "updated_at"
    }
}

// MARK: - Messages

/// Who wrote a chat message.
public enum ChatRole: String, Codable, Equatable, Sendable {
    case user
    case assistant
}

/// One persisted chat message. Assistant messages carry the generated script
/// in `code` and turn diagnostics in `meta`.
public struct ChatMessage: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var sessionID: String
    public var role: ChatRole
    public var content: String
    public var code: String?
    public var meta: JSONValue
    public var seq: Int
    public var insertedAt: Date
    public var updatedAt: Date

    public init(
        id: String, sessionID: String, role: ChatRole, content: String, code: String? = nil,
        meta: JSONValue = .object([:]), seq: Int, insertedAt: Date = Timestamps.now(),
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.sessionID = sessionID
        self.role = role
        self.content = content
        self.code = code
        self.meta = meta
        self.seq = seq
        self.insertedAt = insertedAt
        self.updatedAt = updatedAt ?? insertedAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case sessionID = "session_id"
        case role
        case content
        case code
        case meta
        case seq
        case insertedAt = "inserted_at"
        case updatedAt = "updated_at"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        sessionID = try c.decode(String.self, forKey: .sessionID)
        role = try c.decode(ChatRole.self, forKey: .role)
        content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
        code = try c.decodeIfPresent(String.self, forKey: .code)
        meta = try c.decodeIfPresent(JSONValue.self, forKey: .meta) ?? .object([:])
        seq = try c.decodeIfPresent(Int.self, forKey: .seq) ?? 0
        insertedAt = try c.decode(Date.self, forKey: .insertedAt)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? insertedAt
    }
}

/// A chat history entry as sent to the model (role + text only, never images).
public struct HistoryEntry: Codable, Equatable, Sendable {
    public var role: String
    public var content: String

    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }

    public static let userRole = "user"
    public static let assistantRole = "assistant"

    /// Convenience constructor for a user entry.
    public static func user(_ content: String) -> HistoryEntry {
        HistoryEntry(role: userRole, content: content)
    }

    /// Convenience constructor for an assistant entry.
    public static func assistant(_ content: String) -> HistoryEntry {
        HistoryEntry(role: assistantRole, content: content)
    }
}

// MARK: - Built models

/// The mesh statistics persisted with a built model.
///
/// Serialised with the exact keys the reference contract uses:
/// `{"triangles": n, "bbox_mm": [x, y, z], "volume_mm3": v}`.
public struct MeshFigures: Codable, Equatable, Sendable {
    public var triangles: Int
    public var bboxMM: [Double]
    public var volumeMM3: Double

    public init(triangles: Int, bboxMM: [Double], volumeMM3: Double) {
        self.triangles = triangles
        self.bboxMM = bboxMM
        self.volumeMM3 = volumeMM3
    }

    enum CodingKeys: String, CodingKey {
        case triangles
        case bboxMM = "bbox_mm"
        case volumeMM3 = "volume_mm3"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        triangles = try c.decodeIfPresent(Int.self, forKey: .triangles) ?? 0
        let raw = try c.decodeIfPresent([Double].self, forKey: .bboxMM) ?? []
        bboxMM = raw
        volumeMM3 = try c.decodeIfPresent(Double.self, forKey: .volumeMM3) ?? 0
    }

    /// True when the figures are complete enough to show a model info line:
    /// three finite bbox extents and a finite volume.
    public var isComplete: Bool {
        bboxMM.count == 3 && bboxMM.allSatisfy { $0.isFinite } && volumeMM3.isFinite && triangles >= 0
    }
}

/// A built model row: metadata only, never the artifact files themselves.
public struct BuiltModel: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var sessionID: String
    public var ownerID: String
    public var messageID: String?
    public var mesh: MeshFigures
    public var hasGLB: Bool
    public var scriptFile: String?
    /// Display-only precision guides (rulers, guide lines, guide boxes) the
    /// script drew for this model. Annotation only: never exported, never part
    /// of `mesh`; `nil` when the model has no guides so the journal line stays
    /// identical for guide-free models.
    public var guides: [Guide]?
    public var insertedAt: Date
    public var updatedAt: Date

    public init(
        id: String, sessionID: String, ownerID: String, messageID: String? = nil,
        mesh: MeshFigures, hasGLB: Bool = false, scriptFile: String? = nil,
        guides: [Guide]? = nil,
        insertedAt: Date = Timestamps.now(), updatedAt: Date? = nil
    ) {
        self.id = id
        self.sessionID = sessionID
        self.ownerID = ownerID
        self.messageID = messageID
        self.mesh = mesh
        self.hasGLB = hasGLB
        self.scriptFile = scriptFile
        self.guides = guides
        self.insertedAt = insertedAt
        self.updatedAt = updatedAt ?? insertedAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case sessionID = "session_id"
        case ownerID = "owner_id"
        case messageID = "message_id"
        case mesh
        case hasGLB = "has_glb"
        case scriptFile = "script_file"
        case guides
        case insertedAt = "inserted_at"
        case updatedAt = "updated_at"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        sessionID = try c.decode(String.self, forKey: .sessionID)
        ownerID = try c.decode(String.self, forKey: .ownerID)
        messageID = try c.decodeIfPresent(String.self, forKey: .messageID)
        mesh =
            try c.decodeIfPresent(MeshFigures.self, forKey: .mesh)
            ?? MeshFigures(triangles: 0, bboxMM: [], volumeMM3: 0)
        hasGLB = try c.decodeIfPresent(Bool.self, forKey: .hasGLB) ?? false
        scriptFile = try c.decodeIfPresent(String.self, forKey: .scriptFile)
        guides = try c.decodeIfPresent([Guide].self, forKey: .guides)
        insertedAt = try c.decode(Date.self, forKey: .insertedAt)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? insertedAt
    }
}

// MARK: - Turn drafts

/// The user half of a turn, before ids/seq/timestamps are assigned.
public struct UserDraft: Equatable, Sendable {
    public var content: String
    public var meta: JSONValue

    public init(content: String, meta: JSONValue = .object([:])) {
        self.content = content
        self.meta = meta
    }
}

/// The assistant half of a turn, before ids/seq/timestamps are assigned.
public struct AssistantDraft: Equatable, Sendable {
    public var content: String
    public var code: String?
    public var meta: JSONValue

    public init(content: String, code: String? = nil, meta: JSONValue = .object([:])) {
        self.content = content
        self.code = code
        self.meta = meta
    }
}

/// The built model of a turn, before the row is written.
public struct ModelDraft: Equatable, Sendable {
    public var id: String
    public var mesh: MeshFigures
    public var hasGLB: Bool
    public var scriptFile: String?
    /// Display-only precision guides of the built model, if any.
    public var guides: [Guide]?

    public init(
        id: String, mesh: MeshFigures, hasGLB: Bool = false, scriptFile: String? = nil,
        guides: [Guide]? = nil
    ) {
        self.id = id
        self.mesh = mesh
        self.hasGLB = hasGLB
        self.scriptFile = scriptFile
        self.guides = guides
    }
}

// MARK: - In-flight turn description

/// The photo badge shown on the pending user bubble.
public struct TurnPhoto: Codable, Equatable, Sendable {
    public var label: String
    public var thumb: String?

    public init(label: String, thumb: String? = nil) {
        self.label = label
        self.thumb = thumb
    }
}

/// Snapshot of a session's in-flight turn, used to rebuild the pending bubble
/// when the UI reconnects mid-turn.
public struct TurnInfo: Codable, Equatable, Sendable {
    public var running: Bool
    public var startedMS: Int
    public var message: String
    public var photos: [TurnPhoto]

    public init(running: Bool, startedMS: Int, message: String, photos: [TurnPhoto]) {
        self.running = running
        self.startedMS = startedMS
        self.message = message
        self.photos = photos
    }

    /// An idle session.
    public static let idle = TurnInfo(running: false, startedMS: 0, message: "", photos: [])

    enum CodingKeys: String, CodingKey {
        case running
        case startedMS = "started_ms"
        case message
        case photos
    }
}
