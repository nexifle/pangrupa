// Pangrupa — the model inspector: one figure with its unit, the sections that
// would otherwise be a wall of facts, and the export and script actions.

import PangrupaCore
import PangrupaDesign
import PangrupaGeometry
import SwiftCrossUI

struct InspectorPanel: View {
    @Bindable var model: AppModel
    @Environment(\.chooseFileSaveDestination) var saveDestination

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if let figures = model.model?.mesh, figures.isComplete {
                        heroMetric(figures)
                        LocalRegion(source: model.interaction.inspectorDisclosures) {
                            VStack(alignment: .leading, spacing: 6) {
                                dimensionsSection(figures)
                                if let report = model.printability { printabilitySection(report) }
                                exportSection
                                scriptSection
                                detailsSection
                            }
                        }
                    } else {
                        Text(UIText.inspectorEmpty)
                            .textStyle(Typography.bodySmall, model.surface.muted)
                            .padding(.horizontal, UILayout.pad6)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 3)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollNotFocusable()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(model.workspacePane)
    }

    private var header: some View {
        HStack(spacing: UILayout.pad8) {
            Text(UIText.inspector)
                .textStyle(Typography.label, model.surface.text)
                .lineLimit(1)
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                if model.model?.mesh.isComplete == true {
                    WorkspaceTool(model: model, icon: .parts, label: "Show measurements and exports") {
                        showSections(details: false)
                    }
                    .disclosureTrigger(model)
                    WorkspaceTool(model: model, icon: .info, label: "Show script and details") {
                        showSections(details: true)
                    }
                    .disclosureTrigger(model)
                    PanelFill(fill: model.surface.hairline, radius: 0)
                        .frame(width: Metrics.borderWidth, height: 16)
                        .padding(.horizontal, UILayout.pad4)
                }
                WorkspaceTool(model: model, icon: .inspector, label: UIText.hideInspector) {
                    model.toggleInspector()
                }
            }
            .padding(UILayout.pad4)
            .workspaceCapsule(model)
        }
        .padding(.leading, 18)
        .padding(.trailing, 14)
        .frame(maxWidth: .infinity, minHeight: 58, maxHeight: 58)
    }

    /// Switch between the two useful disclosure presets, without changing
    /// the transcript's disclosure state or locking individual sections.
    private func showSections(details: Bool) {
        let measurements: Set<String> = ["sec-dimensions", "sec-printability", "sec-exports"]
        let metadata: Set<String> = ["sec-script", "sec-details"]
        model.openDisclosures = model.openDisclosures
            .subtracting(details ? measurements : metadata)
            .union(details ? metadata : measurements)
    }

    private func heroMetric(_ figures: MeshFigures) -> some View {
        InspectorRow(
            model: model, icon: .cube, title: UIText.volume.capitalized,
            value: "\(Display.volume(figures.volumeMM3)) mm³", first: true, prominent: true
        )
        .background(PanelFill(fill: model.workspaceGroup, radius: InspectorStyle.radius))
    }

    private func dimensionsSection(_ figures: MeshFigures) -> some View {
        InspectorSection(model: model, id: "sec-dimensions", title: UIText.dimensions) {
            InspectorRow(
                model: model, icon: .arrowHorizontal,
                title: UIText.axisX,
                value: "\(Display.oneDecimal(figures.bboxMM[0])) mm", first: true
            )
            InspectorRow(
                model: model, icon: .arrowDiagonal,
                title: UIText.axisY,
                value: "\(Display.oneDecimal(figures.bboxMM[1])) mm"
            )
            InspectorRow(
                model: model, icon: .arrowVertical,
                title: UIText.axisZ,
                value: "\(Display.oneDecimal(figures.bboxMM[2])) mm"
            )
            InspectorRow(
                model: model, icon: .triangle,
                title: UIText.triangles.capitalized,
                value: Display.grouped(figures.triangles)
            )
        }
    }

    private func printabilitySection(_ report: PrintabilityReport) -> some View {
        InspectorSection(model: model, id: "sec-printability", title: UIText.printability) {
            InspectorRow(
                model: model, icon: .shield,
                title: UIText.manifold,
                value: report.isWatertight ? UIText.watertight : UIText.openMesh, first: true
            )
            InspectorRow(
                model: model, icon: .layers,
                title: UIText.bodies,
                value: Display.grouped(report.components)
            )
            InspectorRow(
                model: model, icon: .angle,
                title: UIText.overhangs,
                value: report.overhangFraction < 0.001
                    ? UIText.overhangNone
                    : "\(Display.oneDecimal(report.overhangFraction * 100))%"
            )
            InspectorRow(
                model: model, icon: .grid,
                title: UIText.bedContact,
                value: "\(Display.oneDecimal(report.baseContactAreaMM2)) mm²"
            )
        }
    }

    private var exportSection: some View {
        InspectorSection(model: model, id: "sec-exports", title: UIText.exportFiles) {
            LocalRegion(source: model.interaction.menuExports) {
                VStack(spacing: 0) {
                    ForEach(model.interaction.menuExports.wrappedValue) { option in
                        InspectorActionRow(
                            model: model, icon: option.kind.inspectorIcon, title: option.title,
                            trailing: .download, help: "\(UIText.save) \(option.fileName)",
                            enabled: option.available, first: option.kind == .stl,
                            action: { export(option.kind) }
                        )
                    }
                }
            }
        }
    }

    private var scriptSection: some View {
        InspectorSection(model: model, id: "sec-script", title: UIText.scriptSection) {
            InspectorRow(
                model: model, icon: .code, title: model.scriptFileName,
                value: model.model?.scriptFile == nil ? UIText.missingFile : UIText.onDisk, first: true
            )
            if let script = model.latestScript {
                InspectorActionRow(
                    model: model, icon: .code, title: UIText.copyScript,
                    trailing: model.copiedID == "inspector-script" ? .check : .copy,
                    help: UIText.copyScript,
                    action: { model.copy(text: script, id: "inspector-script") }
                )
            }
        }
    }

    private var detailsSection: some View {
        InspectorSection(model: model, id: "sec-details", title: UIText.details) {
            InspectorRow(
                model: model, icon: .info, title: UIText.modelID,
                value: model.model.map { String($0.id.prefix(8)) } ?? UIText.empty, first: true
            )
            if let built = model.model?.insertedAt {
                InspectorRow(
                    model: model, icon: .clock,
                    title: UIText.created,
                    value: Display.clock(built)
                )
            }
        }
    }

    private var footer: some View {
        HStack(spacing: UILayout.pad4) {
            Glyph(model: model, icon: .dot, points: 12, role: .clay)
            Text(model.turn.stage?.capitalized ?? "Ready")
                .textStyle(Typography.caption, model.surface.muted)
                .lineLimit(1)
            Spacer(minLength: 0)
            if let built = model.model?.insertedAt {
                Text("\(UIText.created) \(model.relativeTime(built))")
                    .textStyle(Typography.caption, model.surface.muted)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, UILayout.pad16)
        .frame(maxWidth: .infinity, minHeight: 40, maxHeight: 40)
    }

    private func export(_ kind: ExportKind) {
        let name = model.exportFileName(kind)
        let model = self.model
        Task { @MainActor in
            guard let destination = await saveDestination(title: UIText.export, defaultFileName: name)
            else { return }
            model.export(kind, to: destination)
        }
    }
}

// MARK: - Section and row

private enum InspectorStyle {
    static let radius = 11
    static let label = FontStyle(size: 13, weight: .medium, lineHeight: 18)
    static let inset = 11
    static let icon = 16
    static let gap = 8
}

private extension ExportKind {
    var inspectorIcon: Icon {
        switch self {
        case .stl: .triangle
        case .threemf: .layers
        case .step: .cube
        case .glb: .eye
        case .script: .code
        }
    }
}
/// A collapsible inspector section: a quiet chevron row and, when open, its rows.
struct InspectorSection<Content: View>: View {
    let model: AppModel
    let id: String
    let title: String
    @ViewBuilder let content: () -> Content

    private var isOpen: Bool { model.interaction.inspectorDisclosures.wrappedValue.contains(id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: { model.toggleDisclosure(id) }) {
                HStack(spacing: UILayout.pad6) {
                    Text(title)
                        .textStyle(InspectorStyle.label, model.surface.muted)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Glyph(model: model, icon: isOpen ? .chevronDown : .chevronRight, points: 12, role: .muted)
                }
                .padding(.horizontal, InspectorStyle.inset)
                .frame(maxWidth: .infinity, minHeight: 31, maxHeight: 31, alignment: .leading)
            }
            .buttonStyle(.plain)
            .help(title)
            .disclosureTrigger(model)

            if isOpen {
                VStack(spacing: 0) { content() }
                    .background(PanelFill(fill: model.workspaceGroup, radius: InspectorStyle.radius))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .disclosureMotion(model, isOpen: isOpen)
    }
}

private extension View {
    func inspectorLine(_ surface: Surface, first: Bool, height: Double = 36) -> some View {
        VStack(spacing: 0) {
            if !first {
                PanelFill(fill: surface.hairline, radius: 0)
                    .frame(maxWidth: .infinity, minHeight: Metrics.borderWidth, maxHeight: Metrics.borderWidth)
                    .opacity(0.45)
                    .padding(.leading, InspectorStyle.inset + InspectorStyle.icon + InspectorStyle.gap)
            }
            self.padding(.horizontal, InspectorStyle.inset)
                .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .leading)
        }
    }
}

private struct InspectorRow: View {
    let model: AppModel
    let icon: Icon
    let title: String
    let value: String
    var first = false
    var prominent = false

    var body: some View {
        HStack(spacing: InspectorStyle.gap) {
            Glyph(model: model, icon: icon, points: Double(InspectorStyle.icon), role: .muted)
            Text(title)
                .textStyle(InspectorStyle.label, model.surface.text)
                .lineLimit(1)
            Spacer(minLength: 0)
            Text(value)
                .textStyle(prominent ? Typography.buttonLarge : Typography.bodySmall, model.surface.text)
                .opacity(prominent ? 1 : 0.8)
                .lineLimit(1)
        }
        .inspectorLine(model.surface, first: first, height: prominent ? 42 : 36)
        .help("\(title): \(value)")
    }
}

private struct InspectorActionRow: View {
    let model: AppModel
    let icon: Icon
    let title: String
    let trailing: Icon
    let help: String
    var enabled = true
    var first = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: InspectorStyle.gap) {
                Glyph(model: model, icon: icon, points: Double(InspectorStyle.icon), role: .muted)
                Text(title)
                    .textStyle(InspectorStyle.label, enabled ? model.surface.text : model.surface.muted)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if enabled {
                    Glyph(model: model, icon: trailing, points: 15, role: hovering ? .ink : .muted)
                } else {
                    Text(UIText.missingFile).textStyle(Typography.caption, model.surface.muted)
                }
            }
            .inspectorLine(model.surface, first: first)
            .background(
                PanelFill(
                    fill: hovering && enabled ? model.workspaceSelection : Color.clear,
                    radius: Int(UILayout.innerRadius(outer: Double(InspectorStyle.radius), padding: 3, standalone: 8))
                ).padding(3)
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .help(enabled ? help : UIText.missingFile)
    }
}
