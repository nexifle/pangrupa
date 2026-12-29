// Pangrupa — hand-rolled argument parsing for the headless CLI and the
// release-asset tool.
//
// One small parser, no dependencies: options are declared per command
// (`--out DIR` = a value option, `--json` = a flag), `--name=value` works too,
// `--` ends the options, and `-h` / `--help` is always accepted. Anything
// unexpected is a `CLIUsage`, which the caller prints to stderr.

import Foundation

/// A usage problem: the caller prints `message` to stderr and exits 2.
public struct CLIUsage: Error, CustomStringConvertible, Equatable, Sendable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }

    public var description: String { message }
}

/// The parsed argv of one command.
public struct CLIArguments: Equatable, Sendable {
    /// Everything that was not an option, in order.
    public var positionals: [String]
    /// `--name value` pairs (the last occurrence wins).
    public var values: [String: String]
    /// Options that were given without a value (names are stored without dashes).
    public var flags: Set<String>

    public init(
        positionals: [String] = [], values: [String: String] = [:], flags: Set<String> = []
    ) {
        self.positionals = positionals
        self.values = values
        self.flags = flags
    }

    /// True when the flag was given.
    public func flag(_ name: String) -> Bool { flags.contains(name) }

    /// The value of a value option, when it was given.
    public func value(_ name: String) -> String? { values[name] }

    /// The positional at `index`, when present.
    public func positional(_ index: Int) -> String? {
        positionals.indices.contains(index) ? positionals[index] : nil
    }

    /// The positional at `index`, or a usage error naming `label`.
    public func requiredPositional(_ index: Int, _ label: String) throws -> String {
        guard let raw = positional(index), !raw.isEmpty else {
            throw CLIUsage("missing \(label)")
        }
        return raw
    }

    /// A value option that must be present, or a usage error.
    public func requiredValue(_ name: String, _ label: String? = nil) throws -> String {
        guard let raw = value(name), !raw.isEmpty else {
            throw CLIUsage("missing --\(name)\(label.map { " (\($0))" } ?? "")")
        }
        return raw
    }

    /// A whole-number value option.
    public func int(_ name: String) throws -> Int? {
        guard let raw = value(name) else { return nil }
        guard let parsed = Int(raw.trimmingCharacters(in: .whitespaces)) else {
            throw CLIUsage("--\(name) wants a whole number, got \"\(raw)\"")
        }
        return parsed
    }

    /// A decimal value option.
    public func double(_ name: String) throws -> Double? {
        guard let raw = value(name) else { return nil }
        guard let parsed = Double(raw.trimmingCharacters(in: .whitespaces)), parsed.isFinite else {
            throw CLIUsage("--\(name) wants a number, got \"\(raw)\"")
        }
        return parsed
    }
}

/// The argv parser.
public enum CLIParser {
    /// The name of the always-accepted help flag.
    public static let helpFlag = "help"

    /// Parse `argv` (without the program name).
    ///
    /// - Parameters:
    ///   - argv: the arguments after the executable.
    ///   - valueOptions: option names that take a value, without dashes.
    ///   - flagOptions: option names that are plain switch statements, without dashes.
    public static func parse(
        _ argv: [String], valueOptions: [String], flagOptions: [String]
    ) throws -> CLIArguments {
        let values = Set(valueOptions)
        let flags = Set(flagOptions).union([helpFlag])
        var out = CLIArguments()
        var index = 0
        var onlyPositionals = false

        while index < argv.count {
            let arg = argv[index]
            if onlyPositionals {
                out.positionals.append(arg)
                index += 1
                continue
            }
            if arg == "--" {
                onlyPositionals = true
                index += 1
                continue
            }
            if arg == "-h" {
                out.flags.insert(helpFlag)
                index += 1
                continue
            }
            guard arg.hasPrefix("-"), arg != "-", arg.count > 1 else {
                out.positionals.append(arg)
                index += 1
                continue
            }
            guard arg.hasPrefix("--") else {
                throw CLIUsage("unknown option \(arg)")
            }
            let body = String(arg.dropFirst(2))
            guard !body.isEmpty else {
                out.positionals.append(arg)
                index += 1
                continue
            }
            if let equals = body.firstIndex(of: "=") {
                let name = String(body[..<equals])
                let raw = String(body[body.index(after: equals)...])
                if flags.contains(name) {
                    throw CLIUsage("--\(name) does not take a value")
                }
                guard values.contains(name) else {
                    throw CLIUsage("unknown option --\(name)")
                }
                out.values[name] = raw
                index += 1
                continue
            }
            if flags.contains(body) {
                out.flags.insert(body)
                index += 1
                continue
            }
            if values.contains(body) {
                guard index + 1 < argv.count else {
                    throw CLIUsage("--\(body) needs a value")
                }
                out.values[body] = argv[index + 1]
                index += 2
                continue
            }
            throw CLIUsage("unknown option --\(body)")
        }
        return out
    }
}
