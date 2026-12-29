// Pangrupa — the studio canvas and floating view controls.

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
            .overlay(alignment: .top) {
                // Explicit return prevents @ViewBuilder wrapping the hit-gated
                // root in another, always-targetable TupleView1 container.
                return Group {
                    if model.model != nil {
                        LocalRegion(source: model.interaction.viewOptions) { viewMenu }
                            .padding(.top, 6 + 38 + UILayout.pad8)
                    }
                }
                .viewportPopover(.view, model: model)
            }
            .overlay(alignment: .topTrailing) {
                return Group {
                    if model.model != nil {
                        LocalRegion(source: model.interaction.menuExports) { exportMenu }
                            .padding(.trailing, UILayout.pad16)
                    }
                }
                .viewportPopover(.export, model: model)
            }
            .overlay(alignment: .top) {
                if model.model != nil {
                    LocalRegion(source: model.interaction.dock) { viewArea }
                }
            }
            .overlay(alignment: .bottom) {
                LocalRegion(source: model.interaction.dock) { dock }
            }
            .overlay(alignment: .bottomLeading) {
                LocalRegion(source: model.interaction.elapsedSeconds) { runningChip }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SolidFill(model.workspaceCanvas))
    }

    // MARK: Canvas

    @ViewBuilder
    private var canvas: some View {
        #if canImport(Gtk)
        if model.usesGL {
            GLCanvas(model: model)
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
                FastText(UIText.noModel, style: Typography.sectionTitle, color: model.surface.text, lineLimit: 1)
                FastText(UIText.noModelCaption, style: Typography.caption, color: model.surface.muted, lineLimit: 1)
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

    // MARK: View menu and navigation

    private var toolSeparator: some View {
        PanelFill(fill: model.surface.hairline, radius: 0)
            .frame(width: 1, height: 16)
            .padding(.horizontal, 3)
    }

    private let toolInset = 10
    private var viewArea: some View {
        HStack(spacing: 1) {
            LocalRegion(source: model.interaction.viewOptions) {
                LocalRegion(source: model.interaction.menu) {
                    PlainButton(action: { toggleViewportPopover(.view, model: model) }) {
                        HStack(spacing: UILayout.pad6) {
                            FastText(UIText.viewMenu, style: Typography.buttonSmall, color: model.surface.text, lineLimit: 1)
                            Glyph(model: model, icon: model.viewMenuOpen ? .chevronUp : .chevronDown, points: 11)
                        }
                        .padding(.leading, toolInset)
                        // The 11 pt chevron already has 2 pt of clear space on each side.
                        .padding(.trailing, toolInset - 2)
                        .frame(height: 30)
                    }
                    .workspaceFeedback(model, active: model.viewMenuOpen)
                    .pointerMotionTrigger(model)
                    .help(model.viewMenuOpen ? "" : Display.viewSummary(
                        faceStyle: model.faceStyle, xRay: model.xRay,
                        showBackEdges: model.showBackEdges, projection: model.projection
                    ))
                }
            }
            toolSeparator
            navToolCell(
                UIText.orbit, active: model.navigationTool == .orbit,
                help: UIText.orbitTooltip, action: { model.setNavigationTool(.orbit) }
            )
            navToolCell(
                UIText.pan, active: model.navigationTool == .pan,
                help: UIText.panTooltip, action: { model.setNavigationTool(.pan) }
            )
        }
        .padding(UILayout.pad4)
        .workspaceCapsule(model)
        .padding(.top, 6)
    }
    private func navToolCell(
        _ title: String,
        active: Bool,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        PlainButton(action: action) {
            FastText(title, style: Typography.buttonSmall, color: model.surface.text, lineLimit: 1)
                .padding(.horizontal, toolInset)
                .frame(height: 30)
        }
        .workspaceFeedback(model, active: active)
        .help(help)
    }

    private var viewMenu: some View {
        VStack(alignment: .leading, spacing: UILayout.pad12) {
            VStack(alignment: .leading, spacing: UILayout.pad6) {
                FastText(UIText.faceStyleCaps, style: Typography.sectionLabel, color: model.surface.text.opacity(0.84), lineLimit: 1)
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
                FastText(UIText.edgeStyleCaps, style: Typography.sectionLabel, color: model.surface.text.opacity(0.84), lineLimit: 1)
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
                FastText(UIText.cameraCaps, style: Typography.sectionLabel, color: model.surface.text.opacity(0.84), lineLimit: 1)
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
                FastText(UIText.standardViewsCaps, style: Typography.sectionLabel, color: model.surface.text.opacity(0.84), lineLimit: 1)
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
        .background(menuGlass)
        .workspaceBlur(radius: UILayout.panelRadius)
    }

    private func viewCell(
        _ title: String,
        width: Double,
        active: Bool,
        action: @escaping () -> Void
    ) -> some View {
        ViewOption(model: model, title: title, width: width, active: active, action: action)
    }

    // A single material under all the options; only the controls respond to hover.
    private var menuGlass: some View {
        PanelFill(
            fill: model.workspaceCanvas.opacity(model.surface.isDark ? 0.67 : 0.44),
            ring: model.surface.hairline, radius: UILayout.panelRadius
        )
        .overlay {
            if !WorkspaceBackdrop.supported {
                PanelFill(fill: Color.clear, ring: model.workspaceShine, radius: Int(UILayout.innerRadius(
                    outer: Double(UILayout.panelRadius), padding: 1, standalone: Double(UILayout.panelRadius)
                ))).padding(1)
            }
        }
    }

    // MARK: Export

    private var exportMenu: some View {
        // Rows are bare on the popover's one raised surface: a ringed row on a
        // filled tray of the same tone is a box in a box.
        VStack(spacing: 0) {
            ForEach(model.interaction.menuExports.wrappedValue) { option in
                ExportMenuRow(
                    model: model,
                    option: option,
                    action: { export(option.kind) }
                )
            }
        }
        .padding(UILayout.pad6)
        .frame(width: UILayout.exportMenuWidth, alignment: .leading)
        .background(menuGlass)
        .workspaceBlur(radius: UILayout.panelRadius)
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

    @ViewBuilder
    private var dock: some View {
        if model.model != nil {
            HStack(spacing: 3) {
                WorkspaceTool(model: model, icon: .rotateLeft, label: UIText.orbitLeft) {
                    model.orbit(azimuth: -15)
                }
                WorkspaceTool(model: model, icon: .rotateRight, label: UIText.orbitRight) {
                    model.orbit(azimuth: 15)
                }
                toolSeparator
                WorkspaceTool(model: model, icon: .minus, label: UIText.zoomOut) {
                    model.zoom(by: 1 / 1.16)
                }
                FastText("\(model.interaction.dock.wrappedValue.zoomPercent)%", style: Typography.caption, color: model.surface.text, lineLimit: 1)
                    .frame(width: 44)
                WorkspaceTool(model: model, icon: .plus, label: UIText.zoomIn) {
                    model.zoom(by: 1.16)
                }
                WorkspaceTool(model: model, icon: .fit, label: UIText.resetView) {
                    model.resetView()
                }
                toolSeparator
                WorkspaceTool(model: model, icon: .eye, label: UIText.edges, active: model.showEdges) {
                    model.toggleEdges()
                }
                WorkspaceTool(model: model, icon: .play, label: UIText.autoRotate, active: model.autoRotate) {
                    model.toggleAutoRotate()
                }
                WorkspaceTool(model: model, icon: .grid, label: UIText.grid, active: model.showGrid) {
                    model.toggleGrid()
                }
                if model.hasGuides {
                    WorkspaceTool(model: model, icon: .ruler, label: UIText.guides, active: model.showGuides) {
                        model.toggleGuides()
                    }
                }
            }
            .padding(4)
            .workspaceCapsule(model)
            .padding(.bottom, 15)
        }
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

#if canImport(Gtk)
import Gtk
#endif

private struct ViewOption: View {
    let model: AppModel
    let title: String
    let width: Double
    let active: Bool
    let action: () -> Void
    #if !canImport(Gtk)
    @State private var hovering = false
    #endif

    var body: some View {
        #if canImport(Gtk)
        PlainButton(action: action) {
            FastText(title, style: Typography.buttonSmall, color: active ? model.surface.onAccent : model.surface.text, lineLimit: 1)
                .frame(width: width, height: Metrics.buttonHeightSmall)
        }
        .inspect([.onCreate, .afterUpdate]) { (widget: Gtk.Widget) in
            WorkspaceHoverSkin.applyClass("pangrupa-hover-viewopt", active: active, to: widget.widgetPointer)
        }
        .inkFillFocusRing(when: active)
        .help(title)
        #else
        Button(action: action) {
            Text(title)
                .textStyle(Typography.buttonSmall, active ? model.surface.onAccent : model.surface.text)
                .lineLimit(1)
                .frame(width: width, height: Metrics.buttonHeightSmall)
                .background(
                    PanelFill(
                        fill: active ? model.surface.accentFill.opacity(hovering ? 1 : 0.91)
                            : (hovering ? model.workspaceSelection : model.workspaceGroup.opacity(0.80)),
                        ring: hovering || active ? model.workspaceShine : nil,
                        radius: Int(UILayout.innerRadius(
                            outer: Double(UILayout.panelRadius), padding: Double(UILayout.pad12),
                            standalone: Double(UILayout.controlRadius)
                        ).rounded())
                    )
                )
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .inkFillFocusRing(when: active)
        .help(title)
        #endif
    }
}

/// One export entry: the format, its file name and the download glyph, on the
/// popover's own surface.
struct ExportMenuRow: View {
    let model: AppModel
    let option: ExportOption
    let action: () -> Void
    #if !canImport(Gtk)
    @State private var hovering = false
    #endif

    var body: some View {
        #if canImport(Gtk)
        PlainButton(action: action) {
            HStack(spacing: UILayout.pad8) {
                Glyph(model: model, icon: .download, points: 14, role: .muted)
                FastText(option.title, style: Typography.bodySmall, color: option.available ? model.surface.text : model.surface.muted, lineLimit: 1)
                Spacer(minLength: UILayout.pad8)
                FastText(option.available ? option.fileName : UIText.missingFile, style: Typography.monoStats, color: model.surface.text.opacity(0.84), tabular: true, lineLimit: 1)
            }
            .padding(.horizontal, UILayout.pad8)
            .frame(maxWidth: .infinity, minHeight: UILayout.codeHeaderHeight, alignment: .leading)
        }
        .disabled(!option.available)
        .inspect([.onCreate, .afterUpdate]) { (widget: Gtk.Widget) in
            WorkspaceHoverSkin.applyClass("pangrupa-hover-export", to: widget.widgetPointer)
        }
        .help(option.available ? "\(UIText.save) \(option.fileName)" : UIText.missingFile)
        #else
        Button(action: action) {
            HStack(spacing: UILayout.pad8) {
                Glyph(model: model, icon: .download, points: 14, role: .muted)
                Text(option.title)
                    .textStyle(Typography.bodySmall, option.available ? model.surface.text : model.surface.muted)
                    .lineLimit(1)
                Spacer(minLength: UILayout.pad8)
                Text(option.available ? option.fileName : UIText.missingFile)
                    .tabular()
                    .foregroundColor(model.surface.text.opacity(0.84))
                    .lineLimit(1)
            }
            .padding(.horizontal, UILayout.pad8)
            .frame(maxWidth: .infinity, minHeight: UILayout.codeHeaderHeight, alignment: .leading)
            .background(PanelFill(
                fill: hovering && option.available ? model.workspaceSelection : Color.clear,
                radius: Int(UILayout.innerRadius(outer: Double(UILayout.panelRadius),
                    padding: Double(UILayout.pad6), standalone: Double(UILayout.controlRadius)))
            ))
        }
        .buttonStyle(.plain)
        .disabled(!option.available)
        .onHover { hovering = $0 }
        .help(option.available ? "\(UIText.save) \(option.fileName)" : UIText.missingFile)
        #endif
    }
}
