// Pangrupa — presentation formatting: stage words, elapsed time, stats, dates.
//
// Pure functions, no state, so the transcript and the inspector format the same
// numbers the same way and the tests can pin them down.

import Foundation
import PangrupaCore
import PangrupaGeometry

public enum Display {
    // MARK: Turn stage

    /// The stage word a turn event puts in the running chip. `nil` means "no
    /// change" (a `*_done` event or the end of a turn).
    public static func stageLabel(for event: TurnEvent) -> String? {
        switch event {
        case .turnStarted:
            return UIText.stageStarting
        case .fetchStarted:
            return UIText.stageReadingReference
        case .stlStarted:
            return UIText.stageAnalyzingMesh
        case .llmStarted:
            return UIText.stageThinking
        case .execStarted:
            return UIText.stageBuilding
        case .repairStarted(let round, let rounds):
            return UIText.stageFixing(round: round, rounds: rounds)
        case .fetchDone, .stlDone, .llmDone, .execDone, .modelReady:
            return nil
        case .turnDone, .turnFailed:
            return nil
        }
    }

    /// `0s`, `3s`, `42s`, `2m` — elapsed seconds are always shown as whole
    /// seconds while a turn is running, recomputed from the real start time.
    public static func elapsed(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return "\(s)s"
    }

    // MARK: Numbers

    /// One decimal place, always (dimensions in millimetres).
    public static func oneDecimal(_ value: Double) -> String {
        guard value.isFinite else { return UIText.empty }
        let rounded = (value * 10).rounded() / 10
        return String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), rounded)
    }

    /// `1,412` — thousands separators, no decimals.
    public static func grouped(_ value: Int) -> String {
        let negative = value < 0
        let digits = Array(String(abs(value)))
        var out = ""
        for (index, digit) in digits.enumerated() {
            if index > 0, (digits.count - index) % 3 == 0 { out.append(",") }
            out.append(digit)
        }
        return negative ? "-\(out)" : out
    }

    /// `46,810` — a volume in cubic millimetres, rounded to the nearest unit.
    public static func volume(_ cubicMillimetres: Double) -> String {
        guard cubicMillimetres.isFinite else { return UIText.empty }
        return grouped(Int(cubicMillimetres.rounded()))
    }

    /// `60.0 × 40.0 × 30.0 mm` — the three extents in one readout.
    public static func bbox(_ figures: MeshFigures) -> String {
        guard figures.isComplete else { return "" }
        return "\(oneDecimal(figures.bboxMM[0])) × \(oneDecimal(figures.bboxMM[1])) × \(oneDecimal(figures.bboxMM[2])) mm"
    }

    /// The stats strip: `60.0 × 40.0 × 30.0 mm · 412 triangles · 46,810 mm³`.
    public static func statsLine(_ figures: MeshFigures) -> String {
        guard figures.isComplete else { return "" }
        return "\(bbox(figures)) · \(grouped(figures.triangles)) \(UIText.triangles) · \(volume(figures.volumeMM3)) mm³"
    }

    /// `412 triangles`, the compact form for a pill.
    public static func triangleLine(_ figures: MeshFigures) -> String {
        guard figures.isComplete else { return "" }
        return "\(grouped(figures.triangles)) \(UIText.triangles)"
    }

    /// `600 s` — a slider value in seconds.
    public static func seconds(_ value: Int) -> String { "\(value) s" }

    /// `3 rounds` — the repair allowance.
    public static func rounds(_ value: Int) -> String {
        value == 1 ? "1 round" : "\(value) rounds"
    }

    /// `20 MB` — the STL ceiling.
    public static func megabytesLimit(_ value: Int) -> String { "\(value) MB" }

    // MARK: Files

    /// `2.1 MB` — one decimal, megabytes.
    public static func megabytes(_ bytes: Int) -> String {
        let mb = Double(max(0, bytes)) / 1_048_576
        return String(format: "%.1f MB", locale: Locale(identifier: "en_US_POSIX"), mb)
    }

    /// A user's own file size, in the unit that reads honestly at that size:
    /// `0`–`1023` bytes as `684 B`; under a megabyte in whole kilobytes rounded
    /// up (`1025` → `2 KB`, so a small file never reads `0 KB`); from a
    /// megabyte on, `megabytes` (`2.1 MB`). Limits keep `megabytes`: a refusal
    /// fires at or over the limit and has to read against it.
    public static func fileSize(_ bytes: Int) -> String {
        let count = max(0, bytes)
        if count < 1024 { return "\(count) B" }
        if count < 1_048_576 { return "\((count + 1023) / 1024) KB" }
        return megabytes(count)
    }

    /// `model.stl` from a path, for a file caption.
    public static func fileName(_ path: String) -> String {
        (path as NSString).lastPathComponent
    }

    /// Compact label for the viewport's View popover trigger.
    public static func viewSummary(
        faceStyle: FaceStyle,
        xRay: Bool,
        showBackEdges: Bool,
        projection: CameraProjection
    ) -> String {
        var tags: [String] = []
        switch faceStyle {
        case .wireframe: tags.append(UIText.faceWireframe)
        case .hiddenLine: tags.append(UIText.faceHiddenLine)
        case .monochrome: tags.append(UIText.faceMonochrome)
        case .shaded: break
        }
        if xRay { tags.append(UIText.xRay) }
        if showBackEdges { tags.append(UIText.backEdges) }
        switch projection {
        case .parallel: tags.append(UIText.projParallel)
        case .twoPointPerspective: tags.append(UIText.projTwoPoint)
        case .perspective: break
        }
        return tags.isEmpty ? UIText.viewMenu : tags.joined(separator: " · ")
    }

    // MARK: Time

    /// Quiet relative time for the parts list: `just now`, `4 min ago`,
    /// `2 h ago`, `yesterday`, `3 d ago`.
    public static func relative(_ date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 45 { return UIText.justNow }
        if seconds < 3600 { return UIText.minutesAgo(Int((seconds / 60).rounded())) }
        if seconds < 86_400 { return UIText.hoursAgo(Int((seconds / 3600).rounded())) }
        if seconds < 172_800 { return UIText.yesterday }
        return UIText.daysAgo(Int((seconds / 86_400).rounded()))
    }

    /// `14:05` — the clock time a model was built, in the machine's locale.
    public static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let hour = parts.hour ?? 0
        let minute = parts.minute ?? 0
        return String(format: "%02d:%02d", hour, minute)
    }

    /// A path with the home directory folded back to `~`, for a quiet caption.
    public static func shortPath(_ path: String, home: String = NSHomeDirectory()) -> String {
        guard !home.isEmpty, path.hasPrefix(home) else { return path }
        return "~" + path.dropFirst(home.count)
    }
}

// MARK: - Message meta

extension Display {
    /// `true` when the turn needed a repair round that succeeded.
    public static func didRepair(_ meta: JSONValue) -> Bool {
        meta["repaired"]?.boolValue == true
    }

    /// `true` when the model answered without a code block.
    public static func codeMissing(_ meta: JSONValue) -> Bool {
        meta["code_missing"]?.boolValue == true
    }

    /// The redacted failure detail of a turn, if any.
    public static func errorDetail(_ meta: JSONValue) -> String? {
        guard let text = meta["error_detail"]?.stringValue, !text.isEmpty else { return nil }
        return text
    }

    /// The photo badges of a user message: `2 photos attached`. It is the
    /// fallback caption now: a photo that carried a preview is drawn instead.
    public static func photoBadges(_ meta: JSONValue) -> [String] {
        guard let photos = meta["photos"]?.arrayValue, !photos.isEmpty else { return [] }
        return [UIText.photoCount(photos.count)]
    }

    /// The photo previews of a user message: the `thumb` data URLs the core kept
    /// beside each photo. Empty for a text-only turn, and for a photo whose
    /// preview could not be shrunk under the core's 64 KiB ceiling — the bubble
    /// then falls back to `photoBadges`.
    public static func photoThumbs(_ meta: JSONValue) -> [String] {
        guard let photos = meta["photos"]?.arrayValue else { return [] }
        return photos.compactMap { photo in
            guard let thumb = photo["thumb"]?.stringValue, !thumb.isEmpty else { return nil }
            return thumb
        }
    }

    /// The STL badge of a user message: `STL · name · 2.1 MB`, the size shown
    /// as the user's own file (`Display.fileSize`).
    public static func stlBadge(_ meta: JSONValue) -> String? {
        guard let stl = meta["stl"], let name = stl["name"]?.stringValue else { return nil }
        let bytes = stl["bytes"]?.intValue
        return "STL · \(name) · \(fileSize(bytes ?? 0))"
    }

    /// Hard-wraps a code block to `columns` characters. The toolkit's text view
    /// clips a long line instead of breaking it, so the wrap happens here and
    /// the copied text stays the original.
    public static func wrapCode(_ text: String, columns: Int) -> String {
        guard columns > 8 else { return text }
        var out: [String] = []
        for line in text.components(separatedBy: "\n") {
            if line.count <= columns {
                out.append(line)
                continue
            }
            var rest = Substring(line)
            while rest.count > columns {
                let window = rest.prefix(columns)
                if let space = window.lastIndex(of: " "), space > window.startIndex {
                    out.append(String(rest[..<space]))
                    rest = rest[rest.index(after: space)...]
                } else {
                    out.append(String(window))
                    rest = rest.dropFirst(columns)
                }
            }
            if !rest.isEmpty { out.append(String(rest)) }
        }
        return out.joined(separator: "\n")
    }

    /// The first `limit` lines of a long value, so a disclosure stays a
    /// disclosure instead of becoming a wall.
    public static func capLines(_ text: String, limit: Int) -> String {
        let lines = text.components(separatedBy: "\n")
        guard lines.count > limit, limit > 0 else { return text }
        return lines.prefix(limit).joined(separator: "\n") + "\n" + UIText.moreLines(lines.count - limit)
    }
}
