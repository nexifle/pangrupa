// Pangrupa — the system prompt for the Pangrupa Modeling Script dialect.
//
// The base prompt is the main quality lever: it is a bug ledger of mistakes
// models actually make (radius vs diameter, degrees vs radians, flush cuts,
// re-emitting identical code on a correction). Edit it only with evidence.
// The markdown skills under `Resources/Skills` are appended below it.

import Foundation

/// System prompt assembly.
public enum Prompts {
    /// Heading placed above the skills markdown.
    public static let skillsHeading =
        "\n\n# Pangrupa modelling skills (maintained as markdown under Resources/Skills)\n\n"

    /// The dialect system prompt (without skills).
    public static let base = String(decoding: embeddedAssets["Prompts/Base.md"]!, as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)

    /// The full system prompt: base prompt followed by the skills block.
    public static func systemPrompt() -> String {
        base + skillsBlock()
    }

    /// Locate the bundled `Resources/Skills` directory, if present.
    public static func skillsDirectory() -> URL? {
        guard let resourceURL = Bundle.module.resourceURL else { return nil }
        let candidates = [
            resourceURL.appendingPathComponent("Resources", isDirectory: true)
                .appendingPathComponent("Skills", isDirectory: true),
            resourceURL.appendingPathComponent("Skills", isDirectory: true),
        ]
        for url in candidates {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                return url
            }
        }
        return nil
    }

    /// Concatenated markdown from the bundled skills directory, or "" when it is
    /// missing or empty. Files are `Resources/Skills/*.md`; the `NN-name.md`
    /// ordering controls position. Unreadable files are skipped (a broken skill
    /// must never fail a turn).
    public static func skillsBlock() -> String {
        let parts = embeddedAssets.keys.filter { $0.hasPrefix("Skills/") }.sorted().compactMap { path in
            embeddedAssets[path].flatMap { String(data: $0, encoding: .utf8) }?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
        guard !parts.isEmpty else { return "" }
        return skillsHeading + parts.joined(separator: "\n\n---\n\n") + "\n"
    }

    /// Concatenated markdown from `directory` (sorted by filename), or "".
    public static func skillsBlock(directory: URL) -> String {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
            return ""
        }
        let markdown = names.filter { $0.hasSuffix(".md") }.sorted()
        var parts: [String] = []
        for name in markdown {
            let url = directory.appendingPathComponent(name)
            if let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { parts.append(trimmed) }
            }
        }
        guard !parts.isEmpty else { return "" }
        return skillsHeading + parts.joined(separator: "\n\n---\n\n") + "\n"
    }
}
