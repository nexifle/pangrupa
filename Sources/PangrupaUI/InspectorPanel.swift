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
        VStack(alignment: .leading, spacing: UILayout.pad12) {
            header
            if let figures = model.model?.mesh, figures.isComplete {
                content(figures)
            } else {
                emptyState
            }
            Spacer(minLength: UILayout.pad4)
            footer
        }
        .padding(UILayout.pad16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            PanelFill(fill: model.surface.surface, ring: model.surface.edgeCard, radius: UILayout.panelRadius)
        )
    }

    // MARK: Header

    private var header: some View {
        // On the field with a hairline under it — the ink is in the caps label,
        // not in a band (docs/design.md §1: no pale mid-tone slab).
        VStack(spacing: 0) {
            HStack(spacing: UILayout.pad8) {
                Text(UIText.modelCaps)
                    .sectionLabel(model.surface)
                    .lineLimit(1)
                Spacer(minLength: UILayout.pad4)
                if !model.showsInspectorColumn {
                    IconButton(
                        model: model,
                        icon: .close,
                        label: UIText.close,
                        side: UILayout.topBarIconButton,
                        raised: false,
                        action: { model.inspectorOpen = false }
                    )
                }
            }
            .padding(.horizontal, UILayout.pad12)
            .padding(.vertical, UILayout.pad8)
            // The strip fills the column on its own frame: a trailing `Spacer`
            // does not stretch its container in this toolkit (docs/ux.md §14).
            .frame(maxWidth: .infinity, alignment: .leading)
            PanelFill(fill: model.surface.hairline, radius: 0)
                .frame(maxWidth: .infinity, minHeight: Metrics.borderWidth, maxHeight: Metrics.borderWidth)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Empty

    /// The inspector without a model: one calm line. The frame's invitation is
    /// the studio's — a second emblem, caption and button in this column would
    /// only repeat it (docs/ux.md §6).
    private var emptyState: some View {
        Text(UIText.inspectorEmpty)
            .textStyle(Typography.bodySmall, model.surface.muted)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, UILayout.pad4)
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ figures: MeshFigures) -> some View {
        heroMetric(figures)
        dimensionsSection(figures)
        if let report = model.printability { printabilitySection(report) }
        if model.model != nil { exportSection }
        scriptSection
        detailsSection
    }

    /// The hero: the one figure the inspector exists to answer — the solid's
    /// volume, in cubic millimetres. The label is the small-caps voice of the
    /// `MODEL` header, the value is the theme's ink in tabular figures, and the
    /// unit rides on the number so it can never be read as a bare count.
    ///
    /// Nothing else lives here. The three clay bars encoded no quantity a
    /// reader could name (three box extents are not three parts of one scale)
    /// and they carried no legend a reader could parse, while the `X · Y · Z`
    /// line and the triangle count printed the same numbers the Dimensions
    /// block already opens with — one cramped mono line repeating the block
    /// under it. The hero reads one figure; the block below reads the detail.
    ///
    /// Contrast on the wash: the label and the value are both `text` (8.00:1
    /// over `raised` + `accentSoft`); no `muted` line is small here.
    private func heroMetric(_ figures: MeshFigures) -> some View {
        VStack(alignment: .leading, spacing: UILayout.pad4) {
            Text(UIText.volume.uppercased())
                .textStyle(Typography.sectionLabel, model.surface.text)
                .lineLimit(1)
            Text("\(Display.volume(figures.volumeMM3)) mm³")
                .font(.token(Typography.title).tabularDigits())
                .foregroundColor(model.surface.text)
                .lineLimit(1)
        }
        .padding(.horizontal, UILayout.pad12)
        .padding(.vertical, UILayout.pad12)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The hero stat wash: clay over raised, one layer deep.
        .background(Wash(surface: model.surface, radius: UILayout.controlRadius))
    }

    private func dimensionsSection(_ figures: MeshFigures) -> some View {
        InspectorSection(model: model, id: "sec-dimensions", title: UIText.dimensions) {
            InspectorRow(
                surface: model.surface,
                title: UIText.axisX,
                value: "\(Display.oneDecimal(figures.bboxMM[0])) mm"
            )
            InspectorRow(
                surface: model.surface,
                title: UIText.axisY,
                value: "\(Display.oneDecimal(figures.bboxMM[1])) mm"
            )
            InspectorRow(
                surface: model.surface,
                title: UIText.axisZ,
                value: "\(Display.oneDecimal(figures.bboxMM[2])) mm"
            )
            InspectorRow(
                surface: model.surface,
                title: UIText.triangles.capitalized,
                value: Display.grouped(figures.triangles)
            )
        }
    }

    private func printabilitySection(_ report: PrintabilityReport) -> some View {
        InspectorSection(model: model, id: "sec-printability", title: UIText.printability) {
            InspectorRow(
                surface: model.surface,
                title: UIText.manifold,
                value: report.isWatertight ? UIText.watertight : UIText.openMesh
            )
            InspectorRow(
                surface: model.surface,
                title: UIText.bodies,
                value: Display.grouped(report.components)
            )
            InspectorRow(
                surface: model.surface,
                title: UIText.overhangs,
                value: report.overhangFraction < 0.001
                    ? UIText.overhangNone
                    : "\(Display.oneDecimal(report.overhangFraction * 100))%"
            )
            InspectorRow(
                surface: model.surface,
                title: UIText.bedContact,
                value: "\(Display.oneDecimal(report.baseContactAreaMM2)) mm²"
            )
        }
    }

    private var exportSection: some View {
        InspectorSection(model: model, id: "sec-exports", title: UIText.exportFiles) {
            ForEach(model.exportOptions) { option in
                InspectorActionRow(
                    model: model,
                    title: option.title,
                    trailing: option.available ? UIText.save : UIText.missingFile,
                    icon: option.available ? .download : nil,
                    enabled: option.available,
                    action: { export(option.kind) }
                )
            }
        }
    }

    private var scriptSection: some View {
        InspectorSection(model: model, id: "sec-script", title: UIText.scriptSection) {
            InspectorRow(
                surface: model.surface,
                title: model.scriptFileName,
                value: model.model?.scriptFile == nil ? UIText.missingFile : UIText.onDisk
            )
            if let script = model.latestScript {
                InspectorActionRow(
                    model: model,
                    title: UIText.copyScript,
                    trailing: model.copiedID == "inspector-script" ? UIText.copied : UIText.copy,
                    icon: .copy,
                    enabled: true,
                    action: { model.copy(text: script, id: "inspector-script") }
                )
            }
        }
    }

    private var detailsSection: some View {
        InspectorSection(model: model, id: "sec-details", title: UIText.details) {
            InspectorRow(
                surface: model.surface,
                title: UIText.modelID,
                value: model.model.map { String($0.id.prefix(8)) } ?? UIText.empty
            )
            if let built = model.model?.insertedAt {
                InspectorRow(
                    surface: model.surface,
                    title: UIText.created,
                    value: Display.clock(built)
                )
            }
        }
    }

    private var footer: some View {
        HStack(spacing: UILayout.pad6) {
            if let built = model.model?.insertedAt {
                Text("\(UIText.builtPrefix) \(model.relativeTime(built))")
                    .textStyle(Typography.caption, model.surface.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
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

/// A collapsible inspector section: a quiet chevron row and, when open, its rows.
struct InspectorSection<Content: View>: View {
    let model: AppModel
    let id: String
    let title: String
    @ViewBuilder let content: () -> Content

    private var isOpen: Bool { model.openDisclosures.contains(id) }

    /// One table block, one card: the header row and its rows share a single
    /// raised card with a hairline rule between them, so an inspector never
    /// becomes a stack of pills.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: { model.toggleDisclosure(id) }) {
                HStack(spacing: UILayout.pad6) {
                    Glyph(model: model, icon: isOpen ? .chevronDown : .chevronRight, points: 13, role: .muted)
                    Text(title)
                        .textStyle(Typography.label, model.surface.text)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, UILayout.pad12)
                .frame(
                    maxWidth: .infinity, minHeight: Metrics.rowHeight, maxHeight: Metrics.rowHeight,
                    alignment: .leading)
            }
            .buttonStyle(.plain)
            .help(title)

            if isOpen {
                PanelFill(fill: model.surface.hairline, radius: 0)
                    .frame(maxWidth: .infinity, minHeight: Metrics.borderWidth, maxHeight: Metrics.borderWidth)
                VStack(alignment: .leading, spacing: UILayout.pad6) {
                    content()
                }
                .padding(.horizontal, UILayout.pad12)
                .padding(.vertical, UILayout.pad8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Group {
                // An open block is the current model's washed card; a closed row
                // is a plain raised row. The tint is what tells them apart.
                if isOpen {
                    Wash(surface: model.surface, radius: UILayout.controlRadius)
                } else {
                    PanelFill(
                        fill: model.surface.raised, ring: model.surface.edgeCard,
                        radius: UILayout.controlRadius)
                }
            }
        )
    }
}

/// A label on the left, a tabular value on the right.
struct InspectorRow: View {
    let surface: Surface
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: UILayout.pad8) {
            Text(title)
                .textStyle(Typography.bodySmall, surface.muted)
                .lineLimit(1)
            Spacer(minLength: UILayout.pad4)
            Text(value)
                .font(.token(Typography.monoStats).tabularDigits())
                .foregroundColor(surface.text)
                .lineLimit(1)
        }
    }
}

/// A label on the left and an action on the right (save a file, copy the script).
struct InspectorActionRow: View {
    let model: AppModel
    let title: String
    let trailing: String
    var icon: Icon?
    var enabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: UILayout.pad8) {
                Text(title)
                    .textStyle(Typography.bodySmall, model.surface.muted)
                    .lineLimit(1)
                Spacer(minLength: UILayout.pad4)
                if let icon, enabled {
                    Glyph(model: model, icon: icon, points: 13, role: .muted)
                }
                Text(trailing)
                    .textStyle(Typography.buttonSmall, enabled ? model.surface.text : model.surface.muted)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: UILayout.rowCompact, alignment: .leading)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(title)
    }
}
