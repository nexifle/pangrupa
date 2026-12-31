// Inter font files shared by the web builds and Swift resource bundle.

import Foundation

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

/// The font resources and licence shipped with the design assets.
public enum Typography {
    public static let sansFamily = "Inter"
    public static let bundledWeights: [FontWeight] = [.regular, .medium, .semibold, .bold]
    public static let bundledWeightNumbers = bundledWeights.map(\.numericValue)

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
}
