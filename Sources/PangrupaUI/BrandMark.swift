// Pangrupa — the brand emblem, drawn in Swift.
//
// The emblem itself lives in `PangrupaDesign.Emblem` so the app icon, this
// window's top-bar tile and the release bundle all draw from one source. This
// file is the UI's view of it: the emblem at a given point size, tinted for the
// active theme.

import Foundation
import PangrupaDesign
import PangrupaGeometry

public enum BrandMark {
    /// The emblem at `points` × `points`, in the active theme's colours.
    static func image(points: Double, surface: Surface) -> RGBAImage {
        let pixels = max(8, Int((points * IconRenderer.pixelScale).rounded()))
        return Emblem.image(pixels: pixels, colors: surface.colors)
    }
}
