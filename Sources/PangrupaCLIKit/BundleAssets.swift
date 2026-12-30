// Pangrupa — the release assets: the app icon set, the `.desktop` entry and
// the macOS `Info.plist`.
//
// Everything is generated from Swift: the emblem is `PangrupaDesign.Emblem`
// (the same drawing the app shows in its top bar), encoded with
// `PangrupaGeometry.PNG`. No external tool is needed to produce the assets —
// only `iconutil` (macOS) and the Windows installer's `.ico` step sit outside.

import Foundation
import PangrupaDesign
import PangrupaGeometry

/// Product-level constants shared by the CLI, the bundle tool and the docs.
public enum PangrupaProduct {
    /// Display name (also the app bundle / desktop entry name).
    public static let name = "Pangrupa"
    /// One-line description used by the `.desktop` entry and the plist.
    public static let tagline = "Parametric 3D Modeling"
    /// Comment shown by desktop menus and package metadata.
    public static let summary = "Conversational parametric 3D modeling on your desktop"
    /// Release version.
    public static let version = "0.1.0"
    /// Reverse-DNS identifier (macOS bundle id, Linux app id, Windows AppUserModelID).
    public static let bundleID = "com.nexifle.pangrupa"
    /// Executable name inside every bundle.
    public static let executableName = "pangrupa"
    /// Headless CLI executable name.
    public static let cliName: String = {
        let executable = URL(fileURLWithPath: CommandLine.arguments[0])
        switch executable.deletingPathExtension().lastPathComponent.lowercased() {
        case "pangrupa-local": return "pangrupa-local"
        case "pangrupa": return "pangrupa"
        default: return "pangrupa-cli"
        }
    }()
    /// Icon base name (without extension) used by the desktop entry and the plist.
    public static let iconBaseName = "pangrupa"
    /// Oldest macOS the app supports.
    public static let minimumMacOS = "14.0"
    /// SPDX licence identifier.
    public static let license = "MIT"
}

/// The generated release assets.
public enum BundleAssets {
    /// Icon edge lengths in pixels, smallest first.
    public static let iconSizes = [16, 32, 48, 64, 128, 256, 512]

    /// One generated icon file.
    public struct IconFile: Equatable, Sendable {
        /// File name, e.g. `256.png` or `icon_256x256@2x.png`.
        public let name: String
        /// Edge length of the image in pixels.
        public let pixels: Int
        /// PNG bytes.
        public let data: Data
    }

    // MARK: Icons

    /// The emblem at `pixels` × `pixels`, straight-alpha RGBA.
    ///
    /// The art is `PangrupaDesign.Emblem` — the same drawing the app shows in
    /// its top bar — so the icon set and the app can never drift apart.
    public static func iconImage(pixels: Int) -> RGBAImage {
        Emblem.image(pixels: max(8, pixels))
    }

    /// The PNG bytes of one icon size.
    public static func iconPNG(pixels: Int) -> Data {
        iconImage(pixels: pixels).pngData()
    }

    /// The PNG bytes of the bare, transparent-background monochrome tray glyph.
    public static func trayIconPNG(pixels: Int, lightGlyph: Bool) -> Data {
        Emblem.trayImage(pixels: max(8, pixels), lightGlyph: lightGlyph).pngData()
    }

    /// UTF-8 bytes of the Freedesktop `-symbolic.svg` tray glyph for Linux AppIndicator hosts.
    public static func traySymbolicSVG() -> Data {
        Data(Emblem.traySymbolicSVG().utf8)
    }

    /// The plain set: `16.png` … `512.png` (AppImage, AppDir, `.deb`, `.ico`).
    public static func iconSet() -> [IconFile] {
        iconSizes.map { size in
            IconFile(name: "\(size).png", pixels: size, data: iconPNG(pixels: size))
        }
    }

    /// The macOS `AppIcon.appiconset` set, named the way `iconutil` expects.
    ///
    /// Every `@2x` entry is rendered at the doubled pixel size, so each file is
    /// exactly the resolution its name promises.
    public static func appIconSet() -> [IconFile] {
        let points = [16, 32, 128, 256, 512]
        var files: [IconFile] = []
        for size in points {
            files.append(
                IconFile(name: "icon_\(size)x\(size).png", pixels: size, data: iconPNG(pixels: size)))
            files.append(
                IconFile(
                    name: "icon_\(size)x\(size)@2x.png", pixels: size * 2,
                    data: iconPNG(pixels: size * 2)))
        }
        return files
    }

    // MARK: Desktop entry

    /// A freedesktop `.desktop` entry that launches `exec` with `icon`.
    ///
    /// Both paths may contain spaces; the entry quotes them the way the desktop
    /// entry specification requires.
    public static func desktopEntry(exec: String, icon: String) -> String {
        // One main category (Graphics) plus additional ones: two main categories
        // would list the app twice in some menus.
        let categories = "Graphics;3DGraphics;Engineering;"
        let keywords = "CAD;3D;STL;STEP;mesh;model;3D printing;"
        return """
            [Desktop Entry]
            Type=Application
            Version=1.0
            Name=\(PangrupaProduct.name)
            GenericName=\(PangrupaProduct.tagline)
            Comment=\(PangrupaProduct.summary)
            Exec=\(desktopQuoted(exec))
            Icon=\(icon)
            Terminal=false
            Categories=\(categories)
            Keywords=\(keywords)
            StartupNotify=true
            StartupWMClass=\(PangrupaProduct.name)
            SingleMainWindow=true
            X-GNOME-UsesNotifications=false

            """
    }

    /// Quote a path argument for an `Exec=` line the way the specification asks.
    public static func desktopQuoted(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "$", with: "\\$")
            .replacingOccurrences(of: "`", with: "\\`")
        return "\"\(escaped)\""
    }

    // MARK: Info.plist

    /// The `Info.plist` of `Pangrupa.app`.
    public static func infoPlist() -> String {
        let copyright = "Copyright © 2026 Satria Aji Putra. Licensed under the MIT License."
        return """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
            	<key>CFBundleDevelopmentRegion</key>
            	<string>en</string>
            	<key>CFBundleDisplayName</key>
            	<string>\(PangrupaProduct.name)</string>
            	<key>CFBundleExecutable</key>
            	<string>\(PangrupaProduct.executableName)</string>
            	<key>CFBundleIconFile</key>
            	<string>AppIcon</string>
            	<key>CFBundleIdentifier</key>
            	<string>\(PangrupaProduct.bundleID)</string>
            	<key>CFBundleInfoDictionaryVersion</key>
            	<string>6.0</string>
            	<key>CFBundleName</key>
            	<string>\(PangrupaProduct.name)</string>
            	<key>CFBundlePackageType</key>
            	<string>APPL</string>
            	<key>CFBundleShortVersionString</key>
            	<string>\(PangrupaProduct.version)</string>
            	<key>CFBundleVersion</key>
            	<string>\(PangrupaProduct.version)</string>
            	<key>LSApplicationCategoryType</key>
            	<string>public.app-category.graphics-design</string>
            	<key>LSMinimumSystemVersion</key>
            	<string>\(PangrupaProduct.minimumMacOS)</string>
            	<key>NSHighResolutionCapable</key>
            	<true/>
            	<key>NSHumanReadableCopyright</key>
            	<string>\(xmlEscaped(copyright))</string>
            	<key>NSPrincipalClass</key>
            	<string>NSApplication</string>
            	<key>NSSupportsAutomaticGraphicsSwitching</key>
            	<true/>
            </dict>
            </plist>

            """
    }

    /// Escape the five XML entities.
    public static func xmlEscaped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
