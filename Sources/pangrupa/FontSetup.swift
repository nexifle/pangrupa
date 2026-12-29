// Pangrupa — the bundled Inter faces, switched on for the Linux text stack.
//
// SwiftCrossUI's Gtk backend draws text through Pango and fontconfig and asks
// for the generic `sans-serif` family, so the app points fontconfig at the
// Inter TTFs that ship inside `PangrupaDesign`'s resource bundle and prefers
// Inter for the generic sans families. Pure Foundation: one XML file and one
// `setenv`, both before GTK or Pango is initialised.

import Foundation
import PangrupaDesign
#if canImport(Glibc)
import Glibc
#endif

public enum FontSetup {
    /// The name of the configuration file written under the data directory.
    static let configFileName = "fonts.conf"
    static let fontDirectoryName = "fonts"

    /// Installs the bundled fonts for this process. Returns the configuration
    /// path when it wrote one, so the harness can verify it with `fc-match`.
    @discardableResult
    public static func install(
        dataDirectory: URL,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL? {
        #if os(Linux)
        // An operator's own fontconfig wins.
        if let existing = environment["FONTCONFIG_FILE"], !existing.isEmpty { return URL(fileURLWithPath: existing) }
        guard let bundled = Typography.fontURLs().first?.deletingLastPathComponent() else {
            return nil
        }

        let fileManager = FileManager.default
        let directory = dataDirectory.appendingPathComponent(fontDirectoryName, isDirectory: true)
        let configDirectory = dataDirectory.appendingPathComponent("fontconfig", isDirectory: true)
        let configURL = configDirectory.appendingPathComponent(configFileName)
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: configDirectory, withIntermediateDirectories: true)
            // Copy the faces out of the build bundle: the bundle path is stable
            // while the app runs, but a copy keeps the config valid if the
            // binary is replaced underneath a running instance.
            for source in Typography.fontURLs() {
                let destination = directory.appendingPathComponent(source.lastPathComponent)
                if !fileManager.fileExists(atPath: destination.path) {
                    try fileManager.copyItem(at: source, to: destination)
                }
            }
            if !fileManager.fileExists(atPath: directory.appendingPathComponent("OFL.txt").path),
                let licence = Typography.fontLicenseURL
            {
                try? fileManager.copyItem(
                    at: licence, to: directory.appendingPathComponent("OFL.txt"))
            }
            let xml = configuration(fontDirectory: directory.path, cacheDirectory: configDirectory.path)
            try Data(xml.utf8).write(to: configURL, options: .atomic)
        } catch {
            return nil
        }

        setenv("FONTCONFIG_FILE", configURL.path, 1)
        return configURL
        #else
        return nil
        #endif
    }

    /// The fontconfig document: the system configuration, the bundled folder,
    /// and Inter preferred for every generic sans family the toolkit asks for.
    static func configuration(fontDirectory: String, cacheDirectory: String) -> String {
        var rules = ""
        for family in ["sans-serif", "sans", "system-ui", "-apple-system"] {
            rules +=
                """

                    <match target="pattern">
                      <test qual="any" name="family"><string>\(family)</string></test>
                      <edit name="family" mode="prepend" binding="strong"><string>\(Typography.sansFamily)</string></edit>
                    </match>
                """
        }
        return
            """
            <?xml version="1.0"?>
            <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
            <fontconfig>
              <include ignore_missing="yes">/etc/fonts/fonts.conf</include>
              <dir>\(escape(fontDirectory))</dir>
              <cachedir>\(escape(cacheDirectory))</cachedir>\(rules)
            </fontconfig>

            """
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
