// Pangrupa — offline CLI showcase.
//
// The primary showcase ships as `examples/scandi-nightstand.pgs` and is what
// `pangrupa ask --offline-demo` hands to the engine, so the offline demo
// runs the real interpreter, exports and journal with no network involved.

import Foundation

/// The primary showcase part: a minimalist Scandinavian nightstand with open
/// shelves and splayed tapered wooden legs.
public enum SamplePart {
    /// The Pangrupa Modeling Script source (identical to `examples/scandi-nightstand.pgs`).
    public static let source = """
        // Minimalist Scandinavian nightstand — 350 x 300 x 550 mm, open 3-tier shelves and angled tapered legs.
        let width = 350
        let depth = 300
        let height = 550
        let thickness = 18
        let legHeight = 100
        let bodyHeight = height - legHeight
        let shelfWidth = width - 2 * thickness
        let shelfInset = 2

        // Left and right side panels
        let panel = Box(thickness, depth, bodyHeight)
        let panelX = (width - thickness) / 2
        let panelZ = legHeight + bodyHeight / 2
        let leftPanel = panel.translated(x: -panelX, z: panelZ)
        let rightPanel = panel.translated(x: panelX, z: panelZ)

        // Horizontal shelves overlapping side panels by 1 mm per side for clean booleans
        let shelf = Box(shelfWidth + 2, depth - shelfInset * 2, thickness)
        let bottomShelf = shelf.translated(z: legHeight + thickness / 2 + 1)
        let midShelf = shelf.translated(z: legHeight + bodyHeight / 2)
        let topShelf = shelf.translated(z: height - thickness / 2 - 1)
        let body = leftPanel + bottomShelf + rightPanel + midShelf + topShelf

        // Tapered wooden legs splayed outward at 9 degrees
        let tilt = 9
        let topRadius = 19
        let bottomRadius = 10
        let legLength = 114
        let baseLeg = Cone(bottomRadius: bottomRadius, topRadius: topRadius, height: legLength, segments: 40)
        let angledLeg = baseLeg.rotated(y: -tilt)
            .rotated(x: tilt)
            .translated(x: width / 2 - 40, y: depth / 2 - 40, z: 51)

        // Trim leg tips flat against the floor plane
        let floorClip = Box(width + 40, depth + 40, 130).translated(z: 65)
        let leg1 = angledLeg & floorClip
        let leg2 = leg1.mirrored(axis: "x")
        let leg3 = leg1.mirrored(axis: "y")
        let leg4 = leg2.mirrored(axis: "y")

        let part = (body + leg1 + leg2 + leg3 + leg4).baseAtZ()
        """

    /// The reply the offline demo provider sends, as if it came from a model:
    /// a short explanation plus the single `pgs` fence.
    public static let reply = """
        A minimalist Scandinavian nightstand: 350 × 300 × 550 mm, 18 mm panels, open shelves and four splayed tapered legs.

        - Cabinet: open 3-tier body (450 mm tall) above 100 mm legs
        - Shelves: bottom, middle and top boards overlapping the side panels by 1 mm for clean booleans
        - Legs: tapered cones splayed outward at 9°, trimmed flat against the floor plane

        ```pgs
        \(source)
        ```
        """
}
