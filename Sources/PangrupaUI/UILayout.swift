// Pangrupa — workspace measurements and shared control metrics.

import PangrupaDesign

public enum UILayout {
    // MARK: Breakpoints

    /// Width at which both sides can be visible at the same time.
    public static let inspectorBreakpoint: Double = 1100
    /// Below this width the inspector temporarily replaces the left column.
    public static let narrowBreakpoint = inspectorBreakpoint
    /// Smallest window the shell lays out without clipping.
    public static let minWindowWidth: Double = 820
    public static let minWindowHeight: Double = 700

    /// Whether the inspector and the left column fit together.
    public static func showsInspectorColumn(windowWidth: Double) -> Bool {
        windowWidth >= inspectorBreakpoint
    }

    /// The left column and studio remain side by side even on narrow windows.
    public static func isNarrow(windowWidth: Double) -> Bool {
        windowWidth < narrowBreakpoint
    }
    // MARK: Chrome

    public static let topBarHeight: Double = 58
    public static let brandTile: Double = 28
    public static let topBarIconButton: Double = 32
    public static let statusPillHeight: Double = 28

    // MARK: Columns (all inside the token bounds)

    public static let inspectorWidth: Double = 280

    /// Navigator and conversation share one column, including at minimum width.
    public static func chatColumnWidth(windowWidth: Double) -> Double {
        min(356, max(320, (windowWidth * 0.23).rounded()))
    }

    public static func navigatorHeight(windowHeight: Double) -> Double {
        min(364, (windowHeight * 0.40).rounded())
    }

    public static func viewerColumnWidth(
        windowWidth: Double, leftColumn: Bool = true, inspectorColumn: Bool = true
    ) -> Double {
        let left = leftColumn ? chatColumnWidth(windowWidth: windowWidth) : 0
        let right = inspectorColumn && (!leftColumn || showsInspectorColumn(windowWidth: windowWidth))
            ? inspectorWidth : 0
        return max(120, (windowWidth - left - right).rounded(.down))
    }
    // MARK: Radii

    public static let panelRadius: Int = Int(Metrics.radiusPanel)
    public static let controlRadius: Int = Int(Metrics.radiusControl)
    public static let tileRadius: Int = Int(Metrics.radiusControl)

    /// Use the physical inset once: a stroke painted over the edge consumes no layout space.
    /// Past one outer radius the two corners ease apart, becoming independent at two.
    public static func innerRadius(
        outer: Double, border: Double = 0, padding: Double, standalone: Double
    ) -> Double {
        let gap = border + padding
        guard outer > 0, gap < 2 * outer else { return standalone }
        let paired = max(outer * 0.5, outer - gap)
        guard gap > outer else { return paired }
        let t = (gap - outer) / outer
        let blend = t * t * (3 - 2 * t)
        return paired + (standalone - paired) * blend
    }

    // Precompute the fixed workspace insets, independently of redraws and pointer state.
    static let workspaceCapsuleRadius = 19
    static let workspaceToolRadius = Int(innerRadius(
        outer: Double(workspaceCapsuleRadius), padding: Metrics.space4, standalone: 15))
    static let workspaceShineRadius = Int(innerRadius(
        outer: Double(workspaceCapsuleRadius), padding: 1, standalone: Double(workspaceCapsuleRadius)))
    static let segmentRadius = Int(innerRadius(
        outer: Metrics.radiusControl, padding: Metrics.space4, standalone: Metrics.radiusControl))
    // MARK: Sizes

    public static let dockButton: Double = 34
    /// Maximum width of a compact status pill above the preview.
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
    public static let sheetHeight: Double = 652
    public static let sheetColumnGap: Double = Metrics.space32
    /// One column of the settings sheet: the sheet's inner width minus the gap
    /// between the two columns.
    public static let sheetColumnWidth: Double =
        (sheetWidth - Double(pad20 * 2) - sheetColumnGap) / 2

    /// Finite widths also during the toolkit's unconstrained button measurement.
    public static func segmentWidth(count: Int, width: Double = sheetColumnWidth) -> Double {
        let columns = max(count, 1)
        let inner = width - Double(pad4 * (columns + 1))
        return max(1, (inner / Double(columns)).rounded(.down))
    }
    /// The emblem in the empty studio.
    public static let emptyEmblem: Double = 44
    public static let sheetHeaderHeight: Double = 64
    public static let sheetFooterHeight: Double = 56
    public static let settingsIconTile: Double = 36
    public static let popoverWidth: Double = 320
    public static let panelHeaderHeight: Double = 52
    public static let rowCompact: Double = 28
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
