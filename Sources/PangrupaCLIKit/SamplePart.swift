// Pangrupa — built-in showcase parts.
//
// The primary showcase ships as `examples/scandi-nightstand.pgs` and is what
// `pangrupa-cli ask --offline-demo` hands to the engine, so the offline demo
// runs the real interpreter, exports and journal with no network involved.

import Foundation

/// The primary showcase part: a minimalist Scandinavian nightstand with open
/// shelves and splayed tapered wooden legs.
public enum SamplePart {
    /// The natural-language prompt that describes the part.
    public static let prompt =
        "a minimalist Scandinavian nightstand, 350 x 300 x 550 mm, with open shelves and angled tapered legs"

    /// The part's title in the workspace list.
    public static let title = "Scandinavian nightstand"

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
        ```

        Say "make it 620 mm tall" or "make a rounded 70 x 40 mm name tag" and I will rebuild it.
        """

    // MARK: - The precision-guides showcase

    /// The prompt that describes the guide showcase part.
    public static let guidePrompt =
        "a Canon EF to Fujifilm X lens mount adapter with 26.2 mm flange distance, anti-reflection ribs and dimension guides"

    /// The guide part's title in the workspace list.
    public static let guideTitle = "Canon EF to Fuji X adapter"

    /// The Pangrupa Modeling Script for the guide showcase (identical to
    /// `examples/lens-adapter.pgs`).
    public static let guideSource = """
        // Canon EF/EF-S female -> Fujifilm X male lens mount adapter
        // Dimensions in mm | Canon EF mount at bottom | Fujifilm X mount at top
        let ffd = 26.20
        let neckH = 3.60
        let bodyR = 67.50 / 2
        let frontR = 65.00 / 2
        let rearR = 59.80 / 2
        let throatR = 54.20 / 2
        let grooveR = 58.60 / 2
        let baffleR = 51.00 / 2
        let boreR = 42.00 / 2
        let neckR = 43.80 / 2
        let tabR = 47.70 / 2
        let lipH = 2.15
        let grooveH = 3.40
        let tabGap = 1.75
        let tabH = 1.60

        // Outer barrel profile with rear flange, neck and 0.50 mm chamfer
        let outer = [[frontR, 0], [bodyR, 1.25], [bodyR, 21.50],
            [rearR, 25.35], [rearR, ffd], [neckR, ffd],
            [neckR, ffd + neckH - 0.50], [neckR - 0.50, ffd + neckH]]

        // Inner bore with 7 concentric anti-reflection baffle ribs
        var inner = [[boreR, ffd + neckH], [boreR, 22.0]]
        for i in 0..<7 {
            let z = 21.5 - i * 2
            inner = inner + [[21.60, z], [boreR, z - 0.6], [boreR, z - 1.5]]
        }
        inner = inner + [[boreR, 7.0], [baffleR, 6.0],
            [baffleR, grooveH], [grooveR, grooveH],
            [grooveR, lipH], [throatR, lipH], [throatR, 0.40],
            [throatR + 0.40, 0]]
        let shell = revolve(Polygon(outer + inner).on(Plane.XZ), 360, segments: 192)

        // Annular sector helper centered at `angle` with angular width `span`
        func sector(ri, ro, z0, z1, angle, span) {
            let p = Polygon([[ri, z0], [ro, z0], [ro, z1], [ri, z1]])
            return revolve(p.on(Plane.XZ), span, segments: 40).rotated(z: angle - span / 2)
        }

        // Three Canon EF bayonet entry cutouts (viewed from bottom)
        let ef1 = sector(26.0, grooveR - 0.02, -1, 2.70, 90 + 0, 60)
        let ef2 = sector(26.0, grooveR - 0.02, -1, 2.70, 90 + 125, 54)
        let ef3 = sector(26.0, grooveR - 0.02, -1, 2.70, 90 + 242, 50)
        let efBody = shell - [ef1, ef2, ef3]

        // Canon EF locking pin hole (diameter 2.20 mm, pitch radius 29.50 mm)
        let pinEF = Cylinder(radius: 1.10, height: 6, segments: 48)
            .translated(x: 29.50, z: 2).rotated(z: 90 + 300)
        let lockedBody = efBody - pinEF

        // Three Fujifilm X bayonet tabs (viewed from top)
        let zTab = ffd + tabGap
        let fx1 = sector(neckR - 0.35, tabR, zTab, zTab + tabH, 90 - 10, 54)
        let fx2 = sector(neckR - 0.35, tabR, zTab, zTab + tabH, 90 - 132, 48)
        let fx3 = sector(neckR - 0.35, tabR, zTab, zTab + tabH, 90 - 248, 46)
        let mount = lockedBody + [fx1, fx2, fx3]

        // Fujifilm X locking notch (2.60 mm wide, 1.60 mm deep)
        let notch = extrude(Slot(3.40, 2.60), 2.60)
            .translated(x: 25, z: ffd - 1.60).rotated(z: 90 - 135)
        let part = (mount - notch).baseAtZ()

        // Display-only flange distance, throat diameter and overall dimension guides
        ruler(from: [32.5, 0, 0], to: [32.5, 0, ffd], offset: 6, label: "26.20 mm")
        ruler(from: [-27.1, 0, 0], to: [27.1, 0, 0], offset: 8, label: "54.20 mm")
        dimensions()
        """

    /// The reply the guides preview sends, as if from a model: one explanation
    /// and one `pgs` fence.
    public static let guideReply = """
        A Canon EF/EF-S female to Fujifilm X male lens mount adapter with a 26.20 mm flange distance and internal baffle ribs.

        - Outer barrel: 67.50 mm diameter, 29.80 mm total height, 0.50 mm top chamfer
        - Bore: 42.00 mm inner bore with 7 concentric anti-reflection ribs
        - Bayonets: 3 asymmetric Canon EF entry cutouts, locking pin hole, 3 Fujifilm X tabs and locking notch
        - Guides: 26.20 mm flange ruler, 54.20 mm throat ruler and overall dimensions (display-only, never exported)

        ```pgs
        // Canon EF/EF-S female -> Fujifilm X male lens mount adapter
        // Dimensions in mm | Canon EF mount at bottom | Fujifilm X mount at top
        let ffd = 26.20
        let neckH = 3.60
        let bodyR = 67.50 / 2
        let frontR = 65.00 / 2
        let rearR = 59.80 / 2
        let throatR = 54.20 / 2
        let grooveR = 58.60 / 2
        let baffleR = 51.00 / 2
        let boreR = 42.00 / 2
        let neckR = 43.80 / 2
        let tabR = 47.70 / 2
        let lipH = 2.15
        let grooveH = 3.40
        let tabGap = 1.75
        let tabH = 1.60

        // Outer barrel profile with rear flange, neck and 0.50 mm chamfer
        let outer = [[frontR, 0], [bodyR, 1.25], [bodyR, 21.50],
            [rearR, 25.35], [rearR, ffd], [neckR, ffd],
            [neckR, ffd + neckH - 0.50], [neckR - 0.50, ffd + neckH]]

        // Inner bore with 7 concentric anti-reflection baffle ribs
        var inner = [[boreR, ffd + neckH], [boreR, 22.0]]
        for i in 0..<7 {
            let z = 21.5 - i * 2
            inner = inner + [[21.60, z], [boreR, z - 0.6], [boreR, z - 1.5]]
        }
        inner = inner + [[boreR, 7.0], [baffleR, 6.0],
            [baffleR, grooveH], [grooveR, grooveH],
            [grooveR, lipH], [throatR, lipH], [throatR, 0.40],
            [throatR + 0.40, 0]]
        let shell = revolve(Polygon(outer + inner).on(Plane.XZ), 360, segments: 192)

        // Annular sector helper centered at `angle` with angular width `span`
        func sector(ri, ro, z0, z1, angle, span) {
            let p = Polygon([[ri, z0], [ro, z0], [ro, z1], [ri, z1]])
            return revolve(p.on(Plane.XZ), span, segments: 40).rotated(z: angle - span / 2)
        }

        // Three Canon EF bayonet entry cutouts (viewed from bottom)
        let ef1 = sector(26.0, grooveR - 0.02, -1, 2.70, 90 + 0, 60)
        let ef2 = sector(26.0, grooveR - 0.02, -1, 2.70, 90 + 125, 54)
        let ef3 = sector(26.0, grooveR - 0.02, -1, 2.70, 90 + 242, 50)
        let efBody = shell - [ef1, ef2, ef3]

        // Canon EF locking pin hole (diameter 2.20 mm, pitch radius 29.50 mm)
        let pinEF = Cylinder(radius: 1.10, height: 6, segments: 48)
            .translated(x: 29.50, z: 2).rotated(z: 90 + 300)
        let lockedBody = efBody - pinEF

        // Three Fujifilm X bayonet tabs (viewed from top)
        let zTab = ffd + tabGap
        let fx1 = sector(neckR - 0.35, tabR, zTab, zTab + tabH, 90 - 10, 54)
        let fx2 = sector(neckR - 0.35, tabR, zTab, zTab + tabH, 90 - 132, 48)
        let fx3 = sector(neckR - 0.35, tabR, zTab, zTab + tabH, 90 - 248, 46)
        let mount = lockedBody + [fx1, fx2, fx3]

        // Fujifilm X locking notch (2.60 mm wide, 1.60 mm deep)
        let notch = extrude(Slot(3.40, 2.60), 2.60)
            .translated(x: 25, z: ffd - 1.60).rotated(z: 90 - 135)
        let part = (mount - notch).baseAtZ()

        // Display-only flange distance, throat diameter and overall dimension guides
        ruler(from: [32.5, 0, 0], to: [32.5, 0, ffd], offset: 6, label: "26.20 mm")
        ruler(from: [-27.1, 0, 0], to: [27.1, 0, 0], offset: 8, label: "54.20 mm")
        dimensions()
        ```

        Say "make it 620 mm tall" for a taller nightstand or "make a rounded 70 x 40 mm name tag" to switch parts.
        """
}
