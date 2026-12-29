// Pangrupa — the studio: the canvas, the floating tool dock, the export CTA, the
// stats pill and the running chip.

import PangrupaCore
import PangrupaDesign
import PangrupaGeometry
import SwiftCrossUI

struct ViewportPanel: View {
    @Bindable var model: AppModel
    @Environment(\.chooseFileSaveDestination) var saveDestination

    var body: some View {
        LocalRegion(source: model.interaction.preview) {
            canvas.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
            .overlay { if model.model == nil { emptyState } }
            .overlay(alignment: .topLeading) { topLeadingArea }
            .overlay(alignment: .topTrailing) { exportArea }
            .overlay(alignment: .bottom) {
                LocalRegion(source: model.interaction.dock) { dock }
            }
            .overlay(alignment: .bottomLeading) {
                LocalRegion(source: model.interaction.elapsedSeconds) { runningChip }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                PanelFill(
                    fill: model.surface.viewer,
                    ring: model.surface.edgeCard,
                    radius: UILayout.panelRadius
                )
            )
    }

    // MARK: Canvas

    @ViewBuilder
    private var canvas: some View {
        #if canImport(Gtk)
        if model.usesGL {
            GLCanvas(model: model).opacity(model.fade)
        } else {
            rasterCanvas
        }
        #else
        rasterCanvas
        #endif
    }

    @ViewBuilder
    private var rasterCanvas: some View {
        if let preview = model.preview {
            Image(preview.image)
                .resizable()
                .viewportInput(model)
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(model.fade)
        }
    }

    /// The empty studio is the frame's one primary invitation: the emblem, a
    /// short headline, one line of guidance and — while the workspace has no
    /// part yet — the ink CTA that starts one. Everything else on an empty
    /// frame stays quiet: the suggestion cards in the chat column are the
    /// secondary invitation, and the missing-key notice is a quiet line to
    /// Settings, never a modal wall of text.
    private var emptyState: some View {
        VStack(spacing: UILayout.pad12) {
            Image(model.icons.brand(points: UILayout.emptyEmblem, surface: model.surface))
            VStack(spacing: UILayout.pad4) {
                Text(UIText.noModel)
                    .textStyle(Typography.sectionTitle, model.surface.text)
                    .lineLimit(1)
                Text(UIText.noModelCaption)
                    .textStyle(Typography.caption, model.surface.muted)
                    .lineLimit(1)
            }
            if model.sessions.isEmpty {
                ActionButton(
                    surface: model.surface,
                    title: UIText.newPart,
                    kind: .primary,
                    size: .medium,
                    action: { model.newPart() }
                )
                .padding(.top, UILayout.pad4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Stats & View menu

    private var topLeadingArea: some View {
        VStack(alignment: .leading, spacing: UILayout.pad8) {
            if let figures = model.model?.mesh, figures.isComplete {
                StatPill(
                    model: model,
                    icon: .cube,
                    text: Display.bbox(figures),
                    wash: true,
                    maxWidth: UILayout.statsPillBudget(windowWidth: model.windowWidth)
                )
            }
            if model.model != nil {
                LocalRegion(source: model.interaction.dock) { viewArea }
            }
        }
        .padding(UILayout.pad12)
    }

    private var hasCustomViewMode: Bool {
        model.faceStyle != .shaded || model.xRay || model.showBackEdges || model.projection != .perspective
    }

    private var viewArea: some View {
        VStack(alignment: .leading, spacing: UILayout.pad8) {
            HStack(spacing: UILayout.pad8) {
                Button(action: { model.toggleViewMenu() }) {
                    HStack(spacing: UILayout.pad6) {
                        if hasCustomViewMode {
                            PanelFill(fill: model.surface.accent, radius: 3)
                                .frame(width: 6, height: 6)
                        }
                        Text(
                            Display.viewSummary(
                                faceStyle: model.faceStyle,
                                xRay: model.xRay,
                                showBackEdges: model.showBackEdges,
                                projection: model.projection
                            )
                        )
                        .textStyle(Typography.buttonSmall, model.surface.text)
                        .lineLimit(1)
                        Glyph(
                            model: model,
                            icon: model.viewMenuOpen ? .chevronUp : .chevronDown,
                            points: 13,
                            role: .muted
                        )
                    }
                    .padding(.horizontal, UILayout.pad12)
                    .frame(
                        maxWidth: UILayout.statsPillBudget(windowWidth: model.windowWidth),
                        minHeight: Metrics.buttonHeightSmall,
                        maxHeight: Metrics.buttonHeightSmall
                    )
                    .background(
                        PanelFill(
                            fill: model.surface.tray,
                            ring: model.surface.edgeTray,
                            radius: UILayout.controlRadius
                        )
                    )
                }
                .buttonStyle(.plain)
                .help(UIText.viewMenu)

                navigationToolPill
            }

            if model.viewMenuOpen {
                viewMenu
            }
        }
    }

    private var navigationToolPill: some View {
        HStack(spacing: 2) {
            navToolCell(
                UIText.orbit,
                width: 52,
                active: model.navigationTool == .orbit,
                help: UIText.orbitTooltip,
                action: { model.setNavigationTool(.orbit) }
            )
            navToolCell(
                UIText.pan,
                width: 44,
                active: model.navigationTool == .pan,
                help: UIText.panTooltip,
                action: { model.setNavigationTool(.pan) }
            )
        }
        .padding(2)
        .background(
            PanelFill(
                fill: model.surface.tray,
                ring: model.surface.edgeTray,
                radius: UILayout.controlRadius
            )
        )
    }

    private func navToolCell(
        _ title: String,
        width: Double,
        active: Bool,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .textStyle(
                    Typography.buttonSmall,
                    active ? model.surface.onAccent : model.surface.text
                )
                .lineLimit(1)
                .frame(width: width, height: Metrics.buttonHeightSmall - 4)
                .background(
                    PanelFill(
                        fill: active ? model.surface.accentFill : Color.clear,
                        ring: active ? model.surface.edgeSurface : nil,
                        radius: UILayout.controlRadius - 2
                    )
                )
        }
        .buttonStyle(.plain)
        .inkFillFocusRing(when: active)
        .help(help)
    }

    private var viewMenu: some View {
        VStack(alignment: .leading, spacing: UILayout.pad12) {
            VStack(alignment: .leading, spacing: UILayout.pad6) {
                Text(UIText.faceStyleCaps).sectionLabel(model.surface).lineLimit(1)
                HStack(spacing: UILayout.pad4) {
                    viewCell(UIText.faceWireframe, width: UILayout.viewMenuCell2, active: model.faceStyle == .wireframe) {
                        model.setFaceStyle(.wireframe)
                    }
                    viewCell(UIText.faceHiddenLine, width: UILayout.viewMenuCell2, active: model.faceStyle == .hiddenLine) {
                        model.setFaceStyle(.hiddenLine)
                    }
                }
                HStack(spacing: UILayout.pad4) {
                    viewCell(UIText.faceShaded, width: UILayout.viewMenuCell2, active: model.faceStyle == .shaded) {
                        model.setFaceStyle(.shaded)
                    }
                    viewCell(UIText.faceMonochrome, width: UILayout.viewMenuCell2, active: model.faceStyle == .monochrome) {
                        model.setFaceStyle(.monochrome)
                    }
                }
            }

            VStack(alignment: .leading, spacing: UILayout.pad6) {
                Text(UIText.edgeStyleCaps).sectionLabel(model.surface).lineLimit(1)
                HStack(spacing: UILayout.pad4) {
                    viewCell(UIText.xRay, width: UILayout.viewMenuCell2, active: model.xRay) {
                        model.toggleXRay()
                    }
                    viewCell(UIText.backEdges, width: UILayout.viewMenuCell2, active: model.showBackEdges) {
                        model.toggleBackEdges()
                    }
                }
            }

            VStack(alignment: .leading, spacing: UILayout.pad6) {
                Text(UIText.cameraCaps).sectionLabel(model.surface).lineLimit(1)
                HStack(spacing: UILayout.pad4) {
                    viewCell(UIText.projPerspective, width: UILayout.viewMenuCell3, active: model.projection == .perspective) {
                        model.setProjection(.perspective)
                    }
                    viewCell(UIText.projParallel, width: UILayout.viewMenuCell3, active: model.projection == .parallel) {
                        model.setProjection(.parallel)
                    }
                    viewCell(UIText.projTwoPoint, width: UILayout.viewMenuCell3, active: model.projection == .twoPointPerspective) {
                        model.setProjection(.twoPointPerspective)
                    }
                }
            }

            VStack(alignment: .leading, spacing: UILayout.pad6) {
                Text(UIText.standardViewsCaps).sectionLabel(model.surface).lineLimit(1)
                HStack(spacing: UILayout.pad4) {
                    viewCell(UIText.viewIso, width: UILayout.viewMenuCell3, active: model.activeStandardView == .iso) {
                        model.applyStandardView(.iso)
                    }
                    viewCell(UIText.viewTop, width: UILayout.viewMenuCell3, active: model.activeStandardView == .top) {
                        model.applyStandardView(.top)
                    }
                    viewCell(UIText.viewBottom, width: UILayout.viewMenuCell3, active: model.activeStandardView == .bottom) {
                        model.applyStandardView(.bottom)
                    }
                }
                HStack(spacing: UILayout.pad4) {
                    viewCell(UIText.viewFront, width: UILayout.viewMenuCell4, active: model.activeStandardView == .front) {
                        model.applyStandardView(.front)
                    }
                    viewCell(UIText.viewBack, width: UILayout.viewMenuCell4, active: model.activeStandardView == .back) {
                        model.applyStandardView(.back)
                    }
                    viewCell(UIText.viewLeft, width: UILayout.viewMenuCell4, active: model.activeStandardView == .left) {
                        model.applyStandardView(.left)
                    }
                    viewCell(UIText.viewRight, width: UILayout.viewMenuCell4, active: model.activeStandardView == .right) {
                        model.applyStandardView(.right)
                    }
                }
            }
        }
        .padding(UILayout.pad12)
        .frame(width: UILayout.viewMenuWidth, alignment: .leading)
        .background(
            PanelFill(fill: model.surface.raised, ring: model.surface.edgeSurface, radius: UILayout.panelRadius)
        )
    }

    private func viewCell(
        _ title: String,
        width: Double,
        active: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .textStyle(
                    Typography.buttonSmall,
                    active ? model.surface.onAccent : model.surface.text
                )
                .lineLimit(1)
                .frame(width: width, height: Metrics.buttonHeightSmall)
                .background(
                    PanelFill(
                        fill: active ? model.surface.accentFill : model.surface.secondary,
                        ring: active ? model.surface.edgeSurface : model.surface.edgeChip,
                        radius: UILayout.controlRadius
                    )
                )
        }
        .buttonStyle(.plain)
        .inkFillFocusRing(when: active)
        .help(title)
    }

    // MARK: Export

    /// The studio's corner: the inspector toggle (only while the inspector is a
    /// panel rather than a column) beside the one primary action, Export.
    private var exportArea: some View {
        VStack(alignment: .trailing, spacing: UILayout.pad8) {
            if model.model != nil {
                HStack(spacing: UILayout.pad8) {
                    if !model.showsInspectorColumn {
                        IconButton(
                            model: model,
                            icon: .inspector,
                            label: model.inspectorVisible ? UIText.hideInspector : UIText.showInspector,
                            side: Metrics.buttonHeightMedium,
                            active: model.inspectorOpen,
                            action: { model.inspectorOpen.toggle() }
                        )
                    }
                    ActionButton(
                        surface: model.surface,
                        title: model.exportOpen ? UIText.close : UIText.export,
                        kind: .primary,
                        size: .medium,
                        action: {
                            let opening = !model.exportOpen
                            model.exportOpen = opening
                            if opening, model.viewMenuOpen { model.viewMenuOpen = false }
                        }
                    )
                }
                if model.exportOpen { exportMenu }
            }
        }
        .padding(UILayout.pad12)
    }

    private var exportMenu: some View {
        // Rows are bare on the popover's one raised surface: a ringed row on a
        // filled tray of the same tone is a box in a box.
        VStack(spacing: 0) {
            ForEach(model.exportOptions) { option in
                ExportMenuRow(
                    model: model,
                    option: option,
                    action: { export(option.kind) }
                )
            }
        }
        .padding(UILayout.pad6)
        .frame(width: UILayout.exportMenuWidth, alignment: .leading)
        .background(
            PanelFill(fill: model.surface.raised, ring: model.surface.edgeSurface, radius: UILayout.panelRadius)
        )
    }

    private func export(_ kind: ExportKind) {
        let name = model.exportFileName(kind)
        let model = self.model
        Task { @MainActor in
            guard let destination = await saveDestination(title: UIText.export, defaultFileName: name)
            else { return }
            model.export(kind, to: destination)
            model.exportOpen = false
        }
    }

    // MARK: Dock

    /// The dock shrinks one size step in the narrow layout, where the studio
    /// shares the width with the chat column: ten 34 pt tiles would run past
    /// the canvas edge.
    private var dockSide: Double {
        model.isNarrow ? UILayout.dockButtonNarrow : UILayout.dockButton
    }

    private var dockSpacing: Int {
        model.isNarrow ? 0 : UILayout.pad4
    }

    /// The dock exists only while there is a model to act on. An empty studio
    /// shows its one invitation and nothing that merely looks pressable: a tile
    /// that is drawn full-contrast but dead is a control that lies.
    @ViewBuilder
    private var dock: some View {
        if model.model != nil {
            dockBody
        }
    }

    private var dockBody: some View {
        HStack(spacing: dockSpacing) {            IconButton(
                model: model, icon: .rotateLeft, label: UIText.orbitLeft,
                side: dockSide, dimmedWhenDisabled: false, raised: false,
                enabled: model.model != nil,
                action: { model.orbit(azimuth: -15) }
            )
            IconButton(
                model: model, icon: .rotateRight, label: UIText.orbitRight,
                side: dockSide, dimmedWhenDisabled: false, raised: false,
                enabled: model.model != nil,
                action: { model.orbit(azimuth: 15) }
            )
            IconButton(
                model: model, icon: .zoomOut, label: UIText.zoomOut,
                side: dockSide, dimmedWhenDisabled: false, raised: false,
                enabled: model.model != nil,
                action: { model.zoom(by: 0.86) }
            )
            IconButton(
                model: model, icon: .zoomIn, label: UIText.zoomIn,
                side: dockSide, dimmedWhenDisabled: false, raised: false,
                enabled: model.model != nil,
                action: { model.zoom(by: 1.16) }
            )
            IconButton(
                model: model, icon: .fit, label: UIText.resetView,
                side: dockSide, dimmedWhenDisabled: false, raised: false,
                enabled: model.model != nil,
                action: { model.resetView() }
            )
            IconButton(
                model: model, icon: .eye, label: UIText.edges,
                side: dockSide, dimmedWhenDisabled: false,
                active: model.showEdges, raised: false,
                enabled: model.model != nil,
                action: { model.toggleEdges() }
            )
            IconButton(
                model: model, icon: .play, label: UIText.autoRotate,
                side: dockSide, dimmedWhenDisabled: false,
                active: model.autoRotate, raised: false,
                enabled: model.model != nil,
                action: { model.toggleAutoRotate() }
            )
            IconButton(
                model: model, icon: .grid, label: UIText.grid,
                side: dockSide, dimmedWhenDisabled: false,
                active: model.showGrid, raised: false,
                enabled: model.model != nil,
                action: { model.toggleGrid() }
            )
            if model.hasGuides {
                // Only a model that carries precision guides gets the toggle:
                // an always-present button that does nothing is a dead control.
                IconButton(
                    model: model, icon: .ruler, label: UIText.guides,
                    side: dockSide, dimmedWhenDisabled: false,
                    active: model.showGuides, raised: false,
                    enabled: model.model != nil,
                    action: { model.toggleGuides() }
                )
            }
        }
        .padding(UILayout.pad6)
        // One raised tray with bare glyphs on it and clay only for an active
        // toggle. The radius is the dock's own token (`dockRadius`), not the
        // panel's.
        .background(
            PanelFill(fill: model.surface.tray, ring: model.surface.edgeTray, radius: UILayout.dockRadius)
        )
        .padding(.bottom, UILayout.pad12)
    }


    // MARK: Running chip

    @ViewBuilder
    private var runningChip: some View {
        if let stage = model.turn.stage {
            StatPill(
                model: model,
                icon: nil,
                text: "\(stage) · \(Display.elapsed(model.elapsedSeconds))",
                dot: model.surface.borderStrong,
                wash: true,
                maxWidth: UILayout.statsPillMaxWidth
            )
            .padding(UILayout.pad12)
            // Clear of the tool dock below it.
            .padding(.bottom, Int(UILayout.dockButton) + UILayout.pad24)
        }
    }
}

/// One export entry: the format, its file name and the download glyph, on the
/// popover's own surface.
struct ExportMenuRow: View {
    let model: AppModel
    let option: ExportOption
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: UILayout.pad8) {
                Glyph(model: model, icon: .download, points: 14, role: .muted)
                Text(option.title)
                    .textStyle(Typography.bodySmall, model.surface.text)
                    .lineLimit(1)
                Spacer(minLength: UILayout.pad8)
                Text(option.fileName)
                    .tabular()
                    .foregroundColor(model.surface.muted)
                    .lineLimit(1)
            }
            .padding(.horizontal, UILayout.pad8)
            .frame(maxWidth: .infinity, minHeight: UILayout.codeHeaderHeight, alignment: .leading)
        }
        .buttonStyle(.plain)
        .help(option.title)
    }
}
