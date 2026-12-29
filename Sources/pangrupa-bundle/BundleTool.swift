// Pangrupa — the release-asset tool's commands.

import Foundation
import PangrupaCLIKit

enum BundleTool {
    static let name = "pangrupa-bundle"

    static let help = """
        \(name) — generate Pangrupa's release assets

        USAGE
          \(name) icons --out DIR [--appiconset]
          \(name) desktop --out FILE --exec PATH [--icon PATH]
          \(name) plist --out FILE
          \(name) --help | --version

        COMMANDS
          icons     Write the app icon PNG set (16, 32, 48, 64, 128, 256, 512 px)
                    as 16.png … 512.png, or with --appiconset as the names
                    `iconutil` expects (icon_16x16.png … icon_512x512@2x.png).
          desktop   Write a freedesktop .desktop entry that runs --exec and shows
                    --icon (default: the theme icon name "\(PangrupaProduct.iconBaseName)").
          plist     Write the macOS Info.plist for \(PangrupaProduct.name).app.

        Every file is written with its parent directory created, replacing an
        existing file, so re-running is harmless. Assets are generated with
        \(PangrupaProduct.name)'s own emblem and PNG encoder: no other tool is needed.

        EXAMPLES
          \(name) icons --out Packaging/out/icons
          \(name) icons --out Pangrupa.app/Contents/Resources/AppIcon.iconset --appiconset
          \(name) desktop --out Packaging/out/pangrupa.desktop --exec /opt/pangrupa/pangrupa --icon /opt/pangrupa/pangrupa.png
          \(name) plist --out Pangrupa.app/Contents/Info.plist
        """

    static let iconsHelp = """
        \(name) icons — write the app icon PNG set

        USAGE
          \(name) icons --out DIR [--appiconset]

        OPTIONS
          --out DIR       Directory for the PNG files (created when missing)
          --appiconset    Use the macOS iconutil names: icon_16x16.png,
                          icon_16x16@2x.png, icon_32x32.png, … icon_512x512@2x.png
          -h, --help      Show this help

        Without --appiconset the sizes are 16, 32, 48, 64, 128, 256 and 512 px,
        written as 16.png … 512.png.
        """

    static let desktopHelp = """
        \(name) desktop — write a .desktop entry

        USAGE
          \(name) desktop --out FILE --exec PATH [--icon PATH]

        OPTIONS
          --out FILE    The .desktop file to write
          --exec PATH   The executable the launcher runs
          --icon PATH   Absolute path to an icon file, or a theme icon name
                        (default: \(PangrupaProduct.iconBaseName))
          -h, --help    Show this help
        """

    static let plistHelp = """
        \(name) plist — write the macOS Info.plist

        USAGE
          \(name) plist --out FILE

        OPTIONS
          --out FILE    The Info.plist to write
          -h, --help    Show this help
        """

    // MARK: Entry

    static func run(arguments: [String]) -> Int32 {
        guard let command = arguments.first else {
            out(help)
            return 2
        }
        let rest = Array(arguments.dropFirst())
        do {
            switch command {
            case "icons": return try commandIcons(rest)
            case "desktop": return try commandDesktop(rest)
            case "plist": return try commandPlist(rest)
            case "help", "--help", "-h":
                out(help)
                return 0
            case "--version", "-V", "version":
                out("\(name) \(PangrupaProduct.version)")
                return 0
            default:
                throw CLIUsage("unknown command \"\(command)\"")
            }
        } catch let usage as CLIUsage {
            err("\(name) \(command): \(usage.message)")
            err("Run `\(name) \(command) --help` for the options.")
            return 2
        } catch let error as BundleError {
            err("\(name) \(command): \(error.message)")
            return error.code
        } catch {
            err("\(name) \(command): \(error.localizedDescription)")
            return 1
        }
    }

    // MARK: icons

    static func commandIcons(_ argv: [String]) throws -> Int32 {
        let parsed = try CLIParser.parse(argv, valueOptions: ["out"], flagOptions: ["appiconset"])
        if parsed.flag("help") {
            out(iconsHelp)
            return 0
        }
        let dir = fileURL(try parsed.requiredValue("out", "a directory"))
        let files = parsed.flag("appiconset") ? BundleAssets.appIconSet() : BundleAssets.iconSet()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for file in files {
            try write(file.data, to: dir.appendingPathComponent(file.name))
        }
        let sizes = files.map { "\($0.pixels) px" }.joined(separator: ", ")
        out("\(files.count) icons in \(dir.path)")
        out("  \(sizes)")
        return 0
    }

    // MARK: desktop

    static func commandDesktop(_ argv: [String]) throws -> Int32 {
        let parsed = try CLIParser.parse(argv, valueOptions: ["out", "exec", "icon"], flagOptions: [])
        if parsed.flag("help") {
            out(desktopHelp)
            return 0
        }
        let outURL = fileURL(try parsed.requiredValue("out", "a file to write"))
        let exec = try parsed.requiredValue("exec", "the executable the launcher runs")
        let icon = parsed.value("icon") ?? PangrupaProduct.iconBaseName
        let text = BundleAssets.desktopEntry(exec: exec, icon: icon)
        try write(Data(text.utf8), to: outURL)
        out(outURL.path)
        return 0
    }

    // MARK: plist

    static func commandPlist(_ argv: [String]) throws -> Int32 {
        let parsed = try CLIParser.parse(argv, valueOptions: ["out"], flagOptions: [])
        if parsed.flag("help") {
            out(plistHelp)
            return 0
        }
        let outURL = fileURL(try parsed.requiredValue("out", "a file to write"))
        try write(Data(BundleAssets.infoPlist().utf8), to: outURL)
        out(outURL.path)
        return 0
    }

    // MARK: Plumbing

    struct BundleError: Error {
        let message: String
        let code: Int32
    }

    static func fileURL(_ raw: String) -> URL {
        URL(fileURLWithPath: (raw as NSString).expandingTildeInPath).standardizedFileURL
    }

    static func write(_ data: Data, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            throw BundleError(
                message: "could not write \(url.path): \(error.localizedDescription)", code: 1)
        }
    }

    static func out(_ text: String) {
        FileHandle.standardOutput.write(Data((text + "\n").utf8))
    }

    static func err(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }
}
