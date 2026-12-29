// Pangrupa — the built-in showcase part.
//
// The same script ships as `examples/hex-holder.pgs` and is what
// `pangrupa-cli ask --offline-demo` hands to the engine, so the offline demo
// runs the real interpreter, the real exports and the real journal with no
// network involved.

import Foundation

/// The showcase part: a hexagonal pen holder with a wall, a foot and a collar.
public enum SamplePart {
    /// The natural-language prompt that describes the part.
    public static let prompt =
        "a 40 mm hexagonal pen holder, 90 mm tall, with a 3 mm wall and a wider foot"

    /// The part's title in the workspace list.
    public static let title = "40 mm hex pen holder"

    /// The Pangrupa Modeling Script source (identical to `examples/hex-holder.pgs`).
    public static let source = """
        // Hex pen holder — 40 mm across the flats, 90 mm tall, 3 mm wall, 4 mm floor.
        // A hexagonal cup with a wider foot and a ring collar near the top.
        let flats = RegularPolygon(20, 6, majorRadius: false)

        // The cup: the outer prism minus a bore that stops 4 mm above the base and
        // overshoots the rim by 2 mm, so the boolean has clean, closed faces.
        let body = extrude(flats, 90)
        let bore = extrude(RegularPolygon(17, 6, majorRadius: false), 88).translated(z: 4)
        let cup = body - bore

        // The foot (44 mm across the flats) sits on the desk; the collar (42 mm)
        // is a ring, not a solid, so the holder stays open at the top.
        let foot = extrude(RegularPolygon(22, 6, majorRadius: false), 5)
        let collarOuter = extrude(RegularPolygon(21, 6, majorRadius: false), 4).translated(z: 86)
        let collarInner = extrude(RegularPolygon(17, 6, majorRadius: false), 6).translated(z: 85)
        let collar = collarOuter - collarInner

        let part = (cup + foot + collar).baseAtZ()
        """

    /// The reply the offline demo provider sends, as if it came from a model:
    /// a short explanation plus the single `pgs` fence.
    public static let reply = """
        A hexagonal pen holder: 40 mm across the flats, 90 mm tall, 3 mm wall and a 4 mm floor.

        - Cup: a hex prism 40 mm across the flats, 90 mm tall
        - Bore: 34 mm across the flats (17 mm inradius), so the wall is 3 mm all round
        - Floor: 4 mm thick, so it holds pens
        - Foot: 44 mm across the flats, 5 mm tall, so the holder sits flat
        - Collar: a ring 42 mm across the flats, 4 mm tall, 86 mm up from the base

        ```pgs
        // Hex pen holder — 40 mm across the flats, 90 mm tall, 3 mm wall, 4 mm floor.
        // A hexagonal cup with a wider foot and a ring collar near the top.
        let flats = RegularPolygon(20, 6, majorRadius: false)

        // The cup: the outer prism minus a bore that stops 4 mm above the base and
        // overshoots the rim by 2 mm, so the boolean has clean, closed faces.
        let body = extrude(flats, 90)
        let bore = extrude(RegularPolygon(17, 6, majorRadius: false), 88).translated(z: 4)
        let cup = body - bore

        // The foot (44 mm across the flats) sits on the desk; the collar (42 mm)
        // is a ring, not a solid, so the holder stays open at the top.
        let foot = extrude(RegularPolygon(22, 6, majorRadius: false), 5)
        let collarOuter = extrude(RegularPolygon(21, 6, majorRadius: false), 4).translated(z: 86)
        let collarInner = extrude(RegularPolygon(17, 6, majorRadius: false), 6).translated(z: 85)
        let collar = collarOuter - collarInner

        let part = (cup + foot + collar).baseAtZ()
        ```

        Say "make it 110 mm tall" or "add a 6 mm drain hole in the floor" and I will rebuild it.
        """

    // MARK: - The precision-guides showcase

    /// The prompt that describes the guide showcase part.
    public static let guidePrompt =
        "a 20 x 40 x 80 mm PCB case, 2 mm walls and floor, with dimension guides"

    /// The guide part's title in the workspace list.
    public static let guideTitle = "20 x 40 x 80 mm PCB case"

    /// The Pangrupa Modeling Script for the guide showcase (identical to
    /// `examples/pcb-case.pgs`): a PCB sleeve that also draws a board box, a
    /// cavity box, an axis line and the overall dimensions as guides.
    public static let guideSource = """
        // PCB case — a printable sleeve for a 20 x 40 x 80 mm board (2 x 4 x 8 cm).
        // Walls 2 mm, floor 2 mm, 0.5 mm clearance all round; open top so it prints
        // upright. The guides show the board envelope and the cavity it must fit into,
        // plus the overall dimensions — guides are display-only and never exported.
        let boardX = 20
        let boardY = 40
        let boardZ = 80
        let clearance = 0.5
        let wall = 2
        let floor = 2

        let innerX = boardX + 2 * clearance
        let innerY = boardY + 2 * clearance
        let innerZ = boardZ + clearance
        let outerHeight = floor + innerZ

        // Outer block spans z = 0 .. outerHeight; the cavity opens at the top and
        // overshoots it by 2 mm so the cut leaves clean, closed walls.
        let outer = Box(innerX + 2 * wall, innerY + 2 * wall, outerHeight).translated(z: outerHeight / 2)
        let cavity = Box(innerX, innerY, innerZ + 2).translated(z: floor + (innerZ + 2) / 2)
        let part = (outer - cavity).baseAtZ()

        // Guides: the board sits on the floor, the clearance box is the cavity around
        // it. Labels stay numeric — the viewer's glyph set draws digits, `.`, `m`, `×`,
        // `-` and space — and guides are never exported.
        guideBox(at: [0, 0, floor + boardZ / 2], size: [boardX, boardY, boardZ], label: "20.0 × 40.0 × 80.0 mm")
        guideBox(at: [0, 0, floor + innerZ / 2], size: [innerX, innerY, innerZ], label: "21.0 × 41.0 × 80.5 mm")
        guideLine(from: [0, 0, 0], to: [0, 0, outerHeight])
        dimensions()
        """

    /// The reply the guides preview sends, as if from a model: one explanation
    /// and one `pgs` fence.
    public static let guideReply = """
        A printable sleeve for a 20 x 40 x 80 mm board: 2 mm walls, a 2 mm floor and
        0.5 mm clearance all round, open at the top so it prints upright.

        - Cavity: 21 x 41 x 80.5 mm — the board plus 0.5 mm clearance
        - Outer: 25 x 45 x 82.5 mm (2 mm walls, 2 mm floor)
        - Guides: the board box, the cavity box, one axis line and the overall
          dimensions — display-only, never exported

        ```pgs
        // PCB case — a printable sleeve for a 20 x 40 x 80 mm board (2 x 4 x 8 cm).
        // Walls 2 mm, floor 2 mm, 0.5 mm clearance all round; open top so it prints
        // upright. The guides show the board envelope and the cavity it must fit into,
        // plus the overall dimensions — guides are display-only and never exported.
        let boardX = 20
        let boardY = 40
        let boardZ = 80
        let clearance = 0.5
        let wall = 2
        let floor = 2

        let innerX = boardX + 2 * clearance
        let innerY = boardY + 2 * clearance
        let innerZ = boardZ + clearance
        let outerHeight = floor + innerZ

        // Outer block spans z = 0 .. outerHeight; the cavity opens at the top and
        // overshoots it by 2 mm so the cut leaves clean, closed walls.
        let outer = Box(innerX + 2 * wall, innerY + 2 * wall, outerHeight).translated(z: outerHeight / 2)
        let cavity = Box(innerX, innerY, innerZ + 2).translated(z: floor + (innerZ + 2) / 2)
        let part = (outer - cavity).baseAtZ()

        // Guides: the board sits on the floor, the clearance box is the cavity around
        // it. Labels stay numeric — the viewer's glyph set draws digits, `.`, `m`, `×`,
        // `-` and space — and guides are never exported.
        guideBox(at: [0, 0, floor + boardZ / 2], size: [boardX, boardY, boardZ], label: "20.0 × 40.0 × 80.0 mm")
        guideBox(at: [0, 0, floor + innerZ / 2], size: [innerX, innerY, innerZ], label: "21.0 × 41.0 × 80.5 mm")
        guideLine(from: [0, 0, 0], to: [0, 0, outerHeight])
        dimensions()
        ```

        Say "make the walls 3 mm" or "add a 2 mm lip at the top" and I will rebuild it.
        """
}
