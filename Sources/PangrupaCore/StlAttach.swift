// Pangrupa — STL attachment validation and analysis.
//
// One STL per turn. The bytes are decoded, imported, profiled (mesh stats,
// cross-section outlines, orthographic renders) and turned into a prompt block
// plus render images for the LLM. The journal only ever receives metadata
// (`{name, bytes, triangles, bbox_size, volume, components, watertight}` or
// `{name, bytes, error}`) — never the file bytes.

import Foundation
import PangrupaGeometry

/// A raw STL attachment as the UI/clients pass it in.
public struct RawSTL: Equatable, Sendable {
    /// Display name, default `part.stl`.
    public var name: String?
    /// `data:model/stl;base64,...` or `data:application/sla;base64,...`
    public var dataURL: String?

    public init(name: String? = nil, dataURL: String? = nil) {
        self.name = name
        self.dataURL = dataURL
    }
}

/// An STL that passed validation.
public struct ValidatedSTL: Equatable, Sendable {
    /// The trimmed data URL.
    public var dataURL: String
    /// Display name (`part.stl` when the client sent none).
    public var name: String
    /// Decoded byte count.
    public var size: Int
    /// Decoded bytes.
    public var bytes: Data

    public init(dataURL: String, name: String, size: Int, bytes: Data) {
        self.dataURL = dataURL
        self.name = name
        self.size = size
        self.bytes = bytes
    }
}

/// An STL validation failure with a user-safe message.
public struct STLValidationError: Error, Equatable, Sendable, CustomStringConvertible {
    public var message: String

    public init(_ message: String) {
        self.message = message
    }

    public var description: String { message }
}

/// The result of analysing an attached STL.
public struct STLAttachment: Equatable, Sendable {
    /// Text appended to the user message: the mesh analysis block, or the
    /// "could not be analyzed" note on failure.
    public var llmMessageSuffix: String
    /// Orthographic renders (label `"stl"`, media type `image/png`).
    public var images: [InputImage]
    /// Journal metadata (never bytes).
    public var meta: JSONValue

    public init(llmMessageSuffix: String, images: [InputImage], meta: JSONValue) {
        self.llmMessageSuffix = llmMessageSuffix
        self.images = images
        self.meta = meta
    }
}

/// STL validation and analysis.
public enum StlAttach {
    /// The note appended when the STL could not be analyzed.
    public static func failureNote(reason: String) -> String {
        "\n\n[The attached STL could not be analyzed (\(reason)) — ask the user to re-export it as binary or ASCII STL]"
    }

    // MARK: Validation

    /// Validate a raw STL attachment.
    ///
    /// `nil` (or a map with no fields) means "no upload" and succeeds with nil.
    /// One STL per turn; the payload must be a `data:model/stl;base64,` or
    /// `data:application/sla;base64,` URL within `maxMB` megabytes.
    public static func validateSTL(_ raw: RawSTL?, maxMB: Double = 20)
        -> Result<ValidatedSTL?, STLValidationError>
    {
        guard let raw else { return .success(nil) }
        if raw.dataURL == nil && raw.name == nil { return .success(nil) }
        var object: [String: JSONValue] = [:]
        if let name = raw.name { object["name"] = .string(name) }
        if let url = raw.dataURL { object["data_url"] = .string(url) }
        return validateSTL(json: .object(object), maxMB: maxMB)
    }

    /// Validate an STL supplied as raw JSON (the wire shape): `nil` or `{}` mean
    /// no upload; anything that is not an object is rejected.
    public static func validateSTL(json: JSONValue?, maxMB: Double = 20)
        -> Result<ValidatedSTL?, STLValidationError>
    {
        guard let json else { return .success(nil) }
        if json.isNull { return .success(nil) }
        guard let object = json.objectValue else {
            return .failure(
                STLValidationError("stl: must be a map with a data:model/stl;base64 URL"))
        }
        if object.isEmpty { return .success(nil) }
        let url = (object["data_url"]?.stringValue ?? "").trimmingCharacters(
            in: .whitespacesAndNewlines)
        guard let parsed = matchSTLDataURL(url) else {
            return .failure(
                STLValidationError(
                    "stl: not a data:model/stl;base64 or data:application/sla;base64 URL"))
        }
        guard let bytes = Data(base64Encoded: parsed, options: []) else {
            return .failure(STLValidationError("stl: payload is not valid base64"))
        }
        let maxBytes = Int(maxMB * 1_048_576)
        if bytes.count > maxBytes {
            return .failure(
                STLValidationError(
                    "stl: \(megabytes(bytes.count)) MB attached, limit is \(megabytes(maxBytes)) MB"
                ))
        }
        let rawName = (object["name"]?.stringValue ?? "").trimmingCharacters(
            in: .whitespacesAndNewlines)
        let name = rawName.isEmpty ? "part.stl" : rawName
        return .success(
            ValidatedSTL(dataURL: url, name: name, size: bytes.count, bytes: bytes))
    }

    // MARK: Attach

    /// Analyse an STL that passed validation.
    ///
    /// Emits `stlStarted{name}` then `stlDone{...}`. On success the message
    /// gains `"\n\n" + MeshPromptBlock` and each render becomes an `"stl"`
    /// image; on failure the message gains the failure note and the analysis
    /// error is recorded in the metadata. Never throws.
    public static func attachSTL(
        name: String, dataURL: String, bytes: Data, events: (@Sendable (TurnEvent) -> Void)? = nil
    ) -> STLAttachment {
        events?(.stlStarted(name: name))
        let mesh: Mesh
        do {
            mesh = try STLImport.load(bytes)
        } catch {
            let reason = describe(error)
            events?(.stlDone(ok: false, triangles: nil, components: nil, reason: reason))
            return STLAttachment(
                llmMessageSuffix: failureNote(reason: reason), images: [],
                meta: [
                    "name": .string(name), "bytes": .number(Double(bytes.count)),
                    "error": .string(reason),
                ])
        }

        let profile = MeshProfiler.profile(mesh)
        let stats = profile.stats
        let block = MeshPromptBlock.format(name: name, profile: profile)
        var images: [InputImage] = []
        for render in profile.renders {
            guard let data = Data(base64Encoded: render, options: []) else { continue }
            images.append(
                InputImage(
                    dataURL: "data:image/png;base64,\(render)", mediaType: "image/png",
                    bytes: data, label: "stl", size: data.count, thumb: nil))
        }
        events?(
            .stlDone(
                ok: true, triangles: stats.triangles, components: stats.components, reason: nil))
        let meta: JSONValue = [
            "name": .string(name),
            "bytes": .number(Double(bytes.count)),
            "triangles": .number(Double(stats.triangles)),
            "bbox_size": .array(stats.bboxSize.map { .number($0) }),
            "volume": .number(stats.volume),
            "components": .number(Double(stats.components)),
            "watertight": .bool(stats.watertight),
        ]
        return STLAttachment(llmMessageSuffix: "\n\n" + block, images: images, meta: meta)
    }

    // MARK: Internals

    private static let dataURLPattern =
        #"^data:(?:model/stl|application/sla);base64,([A-Za-z0-9+/=]+)$"#

    static func matchSTLDataURL(_ url: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: dataURLPattern),
            let m = re.firstMatch(
                in: url, options: [],
                range: NSRange(location: 0, length: (url as NSString).length)),
            m.numberOfRanges >= 2
        else { return nil }
        return (url as NSString).substring(with: m.range(at: 1))
    }

    private static func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let desc = localized.errorDescription,
            !desc.isEmpty
        {
            return desc
        }
        let text = String(describing: error)
        return text.isEmpty ? "internal error" : text
    }

    private static func megabytes(_ bytes: Int) -> String {
        String(format: "%.1f", Double(bytes) / 1_048_576.0)
    }
}
