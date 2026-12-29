// Pangrupa — design tokens: font roles and the named type styles.
//
// Two families: **Inter** for all interface text — bundled as static latin
// TTFs (400/500/600/700) under `Resources/Fonts/` with its OFL licence — and
// the system monospace for code, stats and coordinates (nothing bundled).
// Every text style is described by size, weight, tracking and line height;
// nothing here is a font object, so both a SwiftCrossUI and a SwiftUI layer
// can resolve the family their own way.

import Foundation

/// The two font families the app uses.
public enum FontFamily: String, Equatable, Sendable {
    /// Interface text — Inter, bundled with the app.
    case sans
    /// Code blocks, stats, identifiers, model coordinates — the system
    /// monospace, not bundled.
    case mono
}

/// A named weight step. The UI layer maps these onto its own weight scale.
public enum FontWeight: String, Equatable, Sendable {
    case regular
    case medium
    case semibold
    case bold

    /// The numeric weight the name stands for (400 / 500 / 600 / 700).
    public var numericValue: Int {
        switch self {
        case .regular: return 400
        case .medium: return 500
        case .semibold: return 600
        case .bold: return 700
        }
    }
}

/// One text style: everything a renderer needs to set a run of text.
public struct FontStyle: Equatable, Sendable {
    /// Em size in points.
    public let size: Double
    public let weight: FontWeight
    /// Letter spacing in ems: `-0.02` is `tracking-[-0.02em]`. Multiply by
    /// `size` for points.
    public let tracking: Double
    /// Line height in points.
    public let lineHeight: Double
    public let family: FontFamily
    /// True when digits must be tabular (fixed width) so numbers do not
    /// jitter as they change: `Font.monospacedDigit()` in SwiftUI, a
    /// `tabular-numerals` feature elsewhere.
    public let tabularDigits: Bool
    /// True for a small-caps section label: set the text uppercased and keep
    /// the tracking.
    public let smallCaps: Bool

    public init(
        size: Double,
        weight: FontWeight,
        tracking: Double = 0,
        lineHeight: Double,
        family: FontFamily = .sans,
        tabularDigits: Bool = false,
        smallCaps: Bool = false
    ) {
        self.size = size
        self.weight = weight
        self.tracking = tracking
        self.lineHeight = lineHeight
        self.family = family
        self.tabularDigits = tabularDigits
        self.smallCaps = smallCaps
    }

    /// Letter spacing in points, ready for a renderer that takes absolute
    /// tracking.
    public var trackingPoints: Double { tracking * size }
}

/// The font roles and their named styles.
public enum Typography {
    // MARK: Families

    /// The bundled interface family. The same string on every platform, so a
    /// renderer can ask for it by name once the font is registered.
    public static let sansFamily = "Inter"
    /// The weights bundled for `sansFamily`, heavy to light order preserved.
    public static let bundledWeights: [FontWeight] = [.regular, .medium, .semibold, .bold]
    /// The numeric weights that ship as files (400, 500, 600, 700).
    public static let bundledWeightNumbers: [Int] = [400, 500, 600, 700]
    /// The sans stack, in preference order: the bundled Inter first, then the
    /// platform UI faces.
    public static let sansStack: [String] = [
        "Inter", "ui-sans-serif", "system-ui", "-apple-system", "BlinkMacSystemFont", "Segoe UI", "sans-serif",
    ]
    /// The monospace stack, in preference order. The system monospace is used
    /// as it is: Pangrupa bundles no mono face.
    public static let monoStack: [String] = [
        "ui-monospace", "SFMono-Regular", "Menlo", "Consolas", "monospace",
    ]

    // MARK: Bundled font files

    /// The folder inside the resource bundle that holds the TTFs and `OFL.txt`.
    public static let fontsDirectoryName = "Fonts"
    /// The Inter licence file that ships next to the fonts (SIL OFL 1.1).
    public static let fontLicenseFileName = "OFL"

    /// The directory of the bundled fonts, or `nil` if the resource bundle is
    /// missing from the install.
    public static var fontsDirectoryURL: URL? {
        Bundle.module.url(forResource: fontsDirectoryName, withExtension: nil)
    }

    /// The bundled Inter TTF for one weight, e.g. `Inter-SemiBold` →
    /// `Inter-600.ttf`.
    public static func fontURL(for weight: FontWeight) -> URL? {
        Bundle.module.url(
            forResource: "\(sansFamily)-\(weight.numericValue)",
            withExtension: "ttf",
            subdirectory: fontsDirectoryName
        )
    }

    /// Every bundled Inter TTF, 400 → 700, in the order of `bundledWeights`.
    /// Empty only when the resource bundle is missing.
    public static func fontURLs() -> [URL] {
        bundledWeights.compactMap { fontURL(for: $0) }
    }

    /// The bundled licence text (SIL OFL 1.1), which must ship with the fonts.
    public static var fontLicenseURL: URL? {
        Bundle.module.url(
            forResource: fontLicenseFileName,
            withExtension: "txt",
            subdirectory: fontsDirectoryName
        )
    }

    /// The name to hand a text renderer for a family: `"Inter"` for `.sans`,
    /// `"monospace"` for `.mono` (no mono face is bundled).
    public static func familyName(for family: FontFamily) -> String {
        switch family {
        case .sans: return sansFamily
        case .mono: return "monospace"
        }
    }

    /// The interface face.
    public static let sans = FontFamily.sans
    /// The monospace face.
    public static let mono = FontFamily.mono

    // MARK: Body

    /// Default body text — cards, panels, chat messages, transcripts.
    public static let body = FontStyle(size: 14, weight: .regular, lineHeight: 20)
    /// Dense body text: card descriptions, list metadata, message timestamps.
    public static let bodySmall = FontStyle(size: 13, weight: .regular, lineHeight: 18)
    /// Field labels. Slightly heavier than `label`, one step larger.
    public static let fieldLabel = FontStyle(size: 14, weight: .medium, lineHeight: 20)
    /// Field hint and error messages.
    public static let fieldMessage = FontStyle(size: 13, weight: .regular, lineHeight: 18)

    // MARK: Buttons

    /// The default button label (md).
    public static let button = FontStyle(size: 14, weight: .semibold, tracking: -0.01, lineHeight: 20)
    /// The sm button label.
    public static let buttonSmall = FontStyle(size: 13, weight: .semibold, tracking: -0.01, lineHeight: 18)
    /// The lg button label.
    public static let buttonLarge = FontStyle(size: 15, weight: .semibold, tracking: -0.01, lineHeight: 20)

    // MARK: Headings

    /// The page or panel title.
    public static let title = FontStyle(size: 22, weight: .semibold, tracking: -0.02, lineHeight: 28)
    /// A card or section heading.
    public static let sectionTitle = FontStyle(size: 16, weight: .semibold, tracking: -0.02, lineHeight: 22)
    /// A small heavy label: a chip, a stat caption, a sidebar group heading.
    public static let label = FontStyle(size: 13, weight: .semibold, lineHeight: 18)
    /// A small-caps section label: sidebar groups, panel eyebrows, field-set
    /// headings. Uppercase the text and keep the +0.08em tracking.
    public static let sectionLabel = FontStyle(
        size: 11, weight: .semibold, tracking: 0.08, lineHeight: 14, smallCaps: true
    )
    /// The smallest text: captions, badges, metadata.
    public static let caption = FontStyle(size: 12, weight: .regular, lineHeight: 16)

    // MARK: Monospace

    /// Script source, tool output, a generated model listing.
    public static let monoCode = FontStyle(
        size: 13, weight: .regular, lineHeight: 20, family: .mono, tabularDigits: true
    )
    /// Numeric stats: vertex and triangle counts, dimensions, timings.
    public static let monoStats = FontStyle(
        size: 13, weight: .medium, lineHeight: 18, family: .mono, tabularDigits: true
    )

    /// The style for a control size: `Typography.button(for: .small)`.
    public static func button(for size: ControlSize) -> FontStyle {
        switch size {
        case .small: return buttonSmall
        case .medium: return button
        case .large: return buttonLarge
        }
    }

    /// The stack of a family, for a UI layer that resolves fonts by name.
    public static func stack(for family: FontFamily) -> [String] {
        switch family {
        case .sans: return sansStack
        case .mono: return monoStack
        }
    }
}
