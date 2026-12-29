// Pangrupa — shell measurements.
//
// Every value is either a `Metrics` token or a documented derivation of one
// inside the bounds a token declares. Views never write a raw number.

import PangrupaDesign

public enum UILayout {
    // MARK: Breakpoints

    /// From this width up the parts rail is the full rail: titled rows, the
    /// search field and the footer.
    public static let fullRailBreakpoint: Double = 1280
    /// From this width up the inspector (MODEL) is its own column; below it the
    /// inspector is a panel the viewport toggles open.
    public static let inspectorBreakpoint: Double = 1100
    /// Window widths below this are the narrow layout: the icon rail, the chat
    /// and the studio side by side at 50/50, and the inspector as a panel.
    public static let narrowBreakpoint: Double = 1100
    /// Smallest window the shell lays out without clipping.
    public static let minWindowWidth: Double = 820
    public static let minWindowHeight: Double = 700

    /// `true` when the rail shows titled rows instead of the 64 pt icon rail.
    public static func showsFullRail(windowWidth: Double) -> Bool {
        windowWidth >= fullRailBreakpoint
    }

    /// `true` when the inspector owns a column of its own.
    public static func showsInspectorColumn(windowWidth: Double) -> Bool {
        windowWidth >= inspectorBreakpoint
    }

    /// `true` when chat and studio share the width 50/50.
    public static func isNarrow(windowWidth: Double) -> Bool {
        windowWidth < narrowBreakpoint
    }
    // MARK: Chrome

    /// One header row (`Metrics.headerHeight`) plus 12 pt of breathing room, so
    /// the 1 pt rule the shell draws underneath sits clear of the content.
    public static let topBarHeight: Double = Metrics.headerHeight + Metrics.space12
    public static let brandTile: Double = 28
    public static let topBarIconButton: Double = 32
    public static let statusPillHeight: Double = 28
    /// The divider between the brand and the breadcrumb.
    public static let topBarDividerHeight: Double = 18

    /// How much of the top bar the breadcrumb may take: wide enough to read a
    /// part name, bounded so the right cluster never competes for it. Derived
    /// from the window so a narrow window gives the cluster its room first.
    public static func breadcrumbBudget(windowWidth: Double) -> Double {
        min(max((windowWidth * 0.30).rounded(), 170), 460)
    }

    /// `true` when `prefix › title` fits the budget with the design's own type
    /// sizes. When it does not, the bar drops the `Parts ›` prefix and shows the
    /// part name alone — a path segment is never ellipsised.
    ///
    /// Text width is estimated from the type size (Inter averages about 0.58 em
    /// per glyph in mixed case); the estimate errs wide, so the prefix goes
    /// before the name ever has to truncate.
    public static func breadcrumbFits(prefix: String, title: String, budget: Double) -> Bool {
        let prefixWidth = estimatedTextWidth(prefix, style: Typography.bodySmall)
        let titleWidth = estimatedTextWidth(title, style: Typography.fieldLabel)
        return prefixWidth + topBarChevron + Double(pad6) * 2 + titleWidth <= budget
    }

    public static func estimatedTextWidth(_ text: String, style: FontStyle) -> Double {
        Double(text.count) * style.size * 0.58
    }

    public static let topBarChevron: Double = 13

    // MARK: Columns (all inside the token bounds)

    /// `sidebarMinWidth...sidebarMaxWidth` is 200...320.
    public static let sidebarWidth: Double = 240
    /// The compact rail: the icon and its clay indicator, nothing else.
    public static let iconRailWidth: Double = 64
    /// `chatPanelMinWidth...chatPanelMaxWidth` is 300...520.
    public static let chatWidth: Double = 396
    /// The chat column when the rail is compact (1100–1279): narrower, so the
    /// studio and the inspector both keep their full width.
    public static let chatWidthCompact: Double = 340
    /// The inspector: a fixed 260 pt column or the same width as a panel.
    public static let inspectorWidth: Double = 260
    /// Gap between panels, and between the panels and the window edge.
    public static let panelGap: Double = Metrics.space12
    /// The narrow drawer is a panel over the content.
    public static let drawerWidth: Double = 264

    /// The single pane of the narrow (tabbed) layout: the window minus the 12 pt
    /// padding, the 64 pt icon rail and the one gap beside it. One pane owns the
    /// width because the chat and the studio are tabs there, not columns.
    public static func narrowPaneWidth(windowWidth: Double) -> Double {
        (windowWidth - Double(pad12 * 2) - iconRailWidth - panelGap).rounded(.down)
    }

    /// The chat column's width for a window: 396 in the full-rail layout, 340 in
    /// the compact one, and the whole pane in the narrow tabbed one.
    public static func chatColumnWidth(windowWidth: Double) -> Double {
        if isNarrow(windowWidth: windowWidth) {
            return narrowPaneWidth(windowWidth: windowWidth)
        }
        return showsFullRail(windowWidth: windowWidth) ? chatWidth : chatWidthCompact
    }

    /// The studio's width for a window — the rectangle the preview is rendered
    /// for. Never a leftover sliver: every column is computed from the same
    /// window width and the same gaps the shell lays out with.
    public static func viewerColumnWidth(windowWidth: Double) -> Double {
        if isNarrow(windowWidth: windowWidth) {
            return narrowPaneWidth(windowWidth: windowWidth)
        }
        let rail = showsFullRail(windowWidth: windowWidth) ? sidebarWidth : iconRailWidth
        let inspector = showsInspectorColumn(windowWidth: windowWidth) ? inspectorWidth + panelGap : 0
        return (windowWidth - Double(pad12 * 2) - rail - chatColumnWidth(windowWidth: windowWidth)
            - Double(panelGap) * 2 - inspector).rounded(.down)
    }
    // MARK: Radii

    public static let panelRadius: Int = Int(Metrics.radiusPanel)
    public static let controlRadius: Int = Int(Metrics.radiusControl)
    public static let tileRadius: Int = Int(Metrics.radiusControl)
    public static let dockRadius: Int = Int(Metrics.radiusPanel)

    // MARK: Sizes

    public static let partRowHeight: Double = 52
    /// The selected row's clay indicator bar on the rail (3 × 16 pt).
    public static let railBarWidth: Double = 3
    public static let railBarHeight: Double = 16
    public static let partRowTile: Double = 28
    public static let dockButton: Double = 34
    /// The widest a stat pill may grow before it truncates. It shares the
    /// canvas corner with the Export button and the inspector toggle, so it can
    /// never run into them.
    public static let statsPillMaxWidth: Double = 260
    public static let sendButtonHeight: Double = Metrics.buttonHeightMedium
    public static let composerFieldHeight: Double = 36
    public static let composerMaxHeight: Double = 160
    public static let searchFieldHeight: Double = 36
    public static let suggestionTile: Double = 24
    public static let suggestionCardHeight: Double = 48
    public static let suggestionHeight: Double = 34
    /// One end of a settings stepper (32 pt target) and the tracks between the
    /// two tiles: a row's track spans the column, the hero's spans the column
    /// less its own padding.
    public static let stepButton: Double = 32
    public static let meterTrackWidth: Double =
        sheetColumnWidth - 2 * (stepButton + Double(pad8))
    public static let meterTrackHeroWidth: Double =
        sheetColumnWidth - Double(pad12 * 2) - 2 * (stepButton + Double(pad8))
    /// The two ACP profile-row widths. A button's label may not take a flexible
    /// width (the toolkit divides an ideal-size proposal by nothing and crashes
    /// converting the infinite width to an Int), so the sheet's buttons carry
    /// fixed widths derived from its column.
    public static let acpAddWidth: Double = sheetColumnWidth - 118
    public static let acpRowWidth: Double = sheetColumnWidth
    public static let sheetWidth: Double = 820
    public static let sheetHeight: Double = 560
    public static let sheetColumnGap: Double = Metrics.space32
    /// One column of the settings sheet: the sheet's inner width minus the gap
    /// between the two columns.
    public static let sheetColumnWidth: Double =
        (sheetWidth - Double(pad20 * 2) - sheetColumnGap) / 2

    /// One segment of a switch with `count` options: the column's inner width
    /// (minus the track's padding on both sides and the gaps between cells)
    /// split evenly. Three options sit in one row; four or more wrap into two
    /// columns — one row of four needs 492 pt inside a 374 pt column.
    public static func segmentWidth(count: Int) -> Double {
        let columns = count <= 3 ? max(count, 1) : 2
        let inner = sheetColumnWidth - Double(pad4 * (columns + 1))
        return (inner / Double(columns)).rounded(.down)
    }
    /// The emblem in the empty studio.
    public static let emptyEmblem: Double = 44
    public static let sheetHeaderHeight: Double = 64
    public static let sheetFooterHeight: Double = 56
    public static let settingsIconTile: Double = 36
    public static let popoverWidth: Double = 320
    public static let panelHeaderHeight: Double = 52
    public static let rowCompact: Double = 28
    /// The compact rail's tile and the narrow layout's dock button: the small
    /// size step of the design system (still a 30 pt target).
    public static let railTile: Double = 32
    public static let dockButtonNarrow: Double = Metrics.buttonHeightSmall
    public static let exportMenuWidth: Double = 264
    public static let viewMenuWidth: Double = 284
    public static let viewMenuCell2: Double = 128
    public static let viewMenuCell3: Double = 84
    public static let viewMenuCell4: Double = 62
    public static let codeHeaderHeight: Double = 32
    public static let runningCardHeight: Double = 44
    public static let elapsedWidth: Double = 34
    /// Columns a mono block is hard-wrapped to, for a given window: the chat
    /// column's inner width divided by the monospace advance (0.6 em at 96 dpi),
    /// minus a column of safety. Derived, so a wider or narrower chat column
    /// re-wraps with the layout.
    public static func codeColumns(for windowWidth: Double) -> Int {
        codeColumns(chatWidth: chatColumnWidth(windowWidth: windowWidth))
    }

    public static func codeColumns(chatWidth: Double) -> Int {
        let advance = Typography.monoCode.size * 0.6 * 96.0 / 72.0
        let available = chatWidth - Double(pad16 * 2) - Double(pad12 * 2) - Double(pad8)
        return max(12, Int(available / advance))
    }

    /// The stats pill's budget in a window: the canvas corner it sits in, less
    /// the export cluster, so it can never overlap the Export button.
    public static func statsPillBudget(windowWidth: Double) -> Double {
        let canvas = viewerColumnWidth(windowWidth: windowWidth)
        let cluster = Double(pad12 * 2) + Metrics.buttonHeightMedium + Double(pad8) + 92
        return min(statsPillMaxWidth, max(120, canvas - cluster))
    }
    /// Rows of a fenced block drawn in the flow before "Show all".
    public static let codeLineLimit: Int = 9
    /// Rows of a disclosure block (error detail, full script) before the cap.
    public static let disclosureLineLimit: Int = 24

    // MARK: Rhythm, as `Int` for the toolkit's padding

    public static let pad4: Int = Int(Metrics.space4)
    public static let pad6: Int = Int(Metrics.space6)
    public static let pad8: Int = Int(Metrics.space8)
    public static let pad12: Int = Int(Metrics.space12)
    public static let pad16: Int = Int(Metrics.space16)
    public static let pad20: Int = Int(Metrics.space20)
    public static let pad24: Int = Int(Metrics.space24)
    public static let pad32: Int = Int(Metrics.space32)

    // MARK: Motion

    /// Cross-fade when the selected part (or the tab) changes.
    public static let fadeSwitch: Double = Metrics.crossFadeDuration
    /// A message appearing.
    public static let fadeMessage: Double = 0.16
    /// A new model image replacing the old one.
    public static let fadeModel: Double = 0.18
    /// The settings sheet rising into place.
    public static let sheetRise: Double = Metrics.riseDuration
    /// How far the sheet rises, in points.
    public static let sheetRiseDistance: Double = Metrics.riseOffset
    /// Step of the animation timer.
    public static let animationStep: Double = 0.033
    /// Copy confirmation lifetime (`Metrics.copyFeedbackDuration` is 1.2 s).
    public static let feedback: Double = Metrics.copyFeedbackDuration
    /// The settings sheet's `Saved` acknowledgement (`Metrics.saveFeedbackDwell`,
    /// 2.0 s). A copy acknowledgement is read the moment it is asked for and
    /// can be short; a save acknowledgement has to survive the sheet's own
    /// rebuild and repaint before anyone sees it, so it outlasts the raster
    /// rather than the click.
    public static let savedFeedback: Double = Metrics.saveFeedbackDwell
    /// Notice row lifetime (`Metrics.noticeDwell`, 2.4 s) — busy refusals,
    /// export feedback, paste notes.
    public static let noticeDwell: Double = Metrics.noticeDwell
    /// Camera re-render debounce.
    public static let cameraDebounce: Double = 0.12
    /// Auto-rotate cadence.
    public static let autoRotateStep: Double = 0.083
    public static let autoRotateDegrees: Double = 2
    /// Running-dots cadence and the full pulse cycle.
    public static let dotStep: Double = Metrics.runningDotPeriod / 8
    public static let dotCycle: Double = Metrics.runningDotPeriod
}
