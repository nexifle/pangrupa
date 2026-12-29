// Pangrupa — terminal formatting for the CLI: numbers, sizes, aligned
// key/value blocks and timestamps. No colours, no terminal detection: the
// output is plain text so it pipes and diffs cleanly.

import Foundation
import PangrupaCore

public enum CLIFormat {
    /// A number with at most `fraction` decimals, trailing zeros trimmed and
    /// `-0` normalised to `0`. Non-finite values become `nan` / `inf`.
    public static func number(_ value: Double, fraction: Int = 3) -> String {
        guard value.isFinite else {
            if value.isNaN { return "nan" }
            return value > 0 ? "inf" : "-inf"
        }
        let places = max(0, min(fraction, 9))
        let scale = pow(10.0, Double(places))
        var rounded = (value * scale).rounded() / scale
        if rounded == 0 { rounded = 0 }
        var text = String(format: "%.\(places)f", rounded)
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        if text == "-0" || text.isEmpty { text = "0" }
        return text
    }

    /// `40 x 40 x 60 mm` for a three-axis extent; `—` otherwise.
    public static func millimetres(_ values: [Double], fraction: Int = 2) -> String {
        guard values.count == 3 else { return "—" }
        return values.map { number($0, fraction: fraction) }.joined(separator: " x ") + " mm"
    }

    /// `512 B`, `12.4 kB`, `3.1 MB`.
    public static func bytes(_ count: Int) -> String {
        let n = Double(max(0, count))
        if count < 1024 { return "\(max(0, count)) B" }
        if n < 1024 * 1024 { return number(n / 1024, fraction: 1) + " kB" }
        if n < 1024 * 1024 * 1024 { return number(n / (1024 * 1024), fraction: 1) + " MB" }
        return number(n / (1024 * 1024 * 1024), fraction: 1) + " GB"
    }

    /// Aligned `key  value` lines with a two-space indent.
    public static func pairs(_ rows: [(String, String)], indent: Int = 2) -> String {
        let pad = String(repeating: " ", count: max(0, indent))
        let width = rows.map { $0.0.count }.max() ?? 0
        return rows.map { key, value in
            let spacer = String(repeating: " ", count: max(1, width - key.count + 2))
            return pad + key + spacer + value
        }.joined(separator: "\n")
    }

    /// `2026-12-28T11:57:00Z` in UTC.
    public static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    /// Indent every line of `text` by `spaces` spaces.
    public static func indent(_ text: String, spaces: Int = 2) -> String {
        let pad = String(repeating: " ", count: max(0, spaces))
        return text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.isEmpty ? "" : pad + $0 }
            .joined(separator: "\n")
    }

    /// Pretty-printed, key-sorted JSON for `--json` output.
    public static func json(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value),
            let text = String(data: data, encoding: .utf8)
        else { return "{}" }
        return text
    }
}
