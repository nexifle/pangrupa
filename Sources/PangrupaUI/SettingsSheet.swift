// Pangrupa — the settings sheet and the small overlays.
//
// The sheet is the one modal in the app: a two-column card over a scrim. The
// left column is the provider the app talks to; the right column is how much
// work one turn may do. Validation messages come from `PangrupaCore`'s own
// `SettingsValidation`, mapped onto the row that owns the field.

import PangrupaCore
import PangrupaDesign
import SwiftCrossUI

#if canImport(Gtk)
    import CGtk
    import Gtk
#endif
struct SettingsSheet: View {
    @Bindable var model: AppModel
    var availableWidth: Double? = nil
    var availableHeight: Double? = nil

    var body: some View {
        VStack(spacing: 0) {
            header
            hairline
            ScrollView {
                HStack(alignment: .top, spacing: Int(UILayout.sheetColumnGap)) {
                    providerColumn
                        .frame(width: columnWidth, alignment: .topLeading)
                    generationColumn
                        .frame(width: columnWidth, alignment: .topLeading)
                }
                .padding(.horizontal, UILayout.pad20)
                .padding(.vertical, UILayout.pad12)
            }
            .scrollNotFocusable()
            .frame(width: sheetWidth, height: sheetHeight - 2 * Metrics.borderWidth
                - UILayout.sheetHeaderHeight - UILayout.sheetFooterHeight, alignment: .topLeading)
            hairline
            footer
        }
        .frame(width: sheetWidth, height: sheetHeight)
        .background(
            PanelFill(fill: model.workspaceFloatingGlass, ring: model.surface.hairline, radius: UILayout.panelRadius)
        )
        .workspaceBlur(radius: UILayout.panelRadius)
        .onSubmit { model.saveSettings() }
        // The keyboard must land on the sheet, not on the composer behind the
        // scrim: a keystroke meant for a field here would edit the chat draft.
        .sheetFocused()
    }

    // MARK: Sizes

    /// Keep 12 pt of scrim on each side at the minimum desktop width.
    private var sheetWidth: Double {
        min(UILayout.sheetWidth, max(SettingsSheet.minSheetWidth, (availableWidth ?? model.windowWidth) - Double(UILayout.pad12 * 2)))
    }

    /// The provider segments and meter tracks set the minimum column width.
    private static let minSheetWidth: Double = 680

    /// Leave room for vision actions without pushing the footer past the sheet edge.
    private var sheetHeight: Double {
        min(UILayout.sheetHeight, max(480, (availableHeight ?? model.windowHeight) - Double(UILayout.pad12 * 2)))
    }
    /// One column: the sheet less its padding and the gap between the columns.
    private var columnWidth: Double {
        ((sheetWidth - Double(UILayout.pad20 * 2) - UILayout.sheetColumnGap) / 2).rounded(.down)
    }

    private var contentWidth: Double { columnWidth - Double(SettingsStyle.inset * 2) }
    private var stepTrackWidth: Double {
        contentWidth - 2 * (UILayout.stepButton + Double(UILayout.pad8))
    }

    /// The `Add agent` button's target width: the column less room for the
    /// `Remove agent` action beside it.
    private var addAgentWidth: Double {
        max(120, contentWidth - 118)
    }
    // MARK: Header

    private var header: some View {
        HStack(spacing: UILayout.pad12) {
            Glyph(model: model, icon: .gear, points: 20, role: .muted)
            Text(UIText.settings)
                .textStyle(Typography.sectionTitle, model.surface.text)
                .lineLimit(1)
                .help(UIText.settingsSubtitle)
            Spacer(minLength: UILayout.pad8)
            Text(model.settingsDraft.providerSummary)
                .textStyle(Typography.bodySmall, model.surface.muted)
                .lineLimit(1)
                .help(model.settingsDraft.providerSummary)
            IconButton(
                model: model,
                icon: .close,
                label: UIText.close,
                raised: false,
                action: { model.cancelSettings() }
            )
        }
        .padding(.horizontal, UILayout.pad20)
        .frame(maxWidth: .infinity, minHeight: UILayout.sheetHeaderHeight, maxHeight: UILayout.sheetHeaderHeight)
    }

    private var hairline: some View {
        PanelFill(fill: model.surface.hairline, radius: 0)
            .frame(maxWidth: .infinity, minHeight: Metrics.borderWidth, maxHeight: Metrics.borderWidth)
    }

    // MARK: Left column — the provider

    private var providerColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(UIText.sectionProvider)
                .textStyle(Typography.label, model.surface.muted)
            SegmentedChoice(
                surface: model.surface,
                columnWidth: columnWidth,
                options: SettingsDraft.providers,
                selection: model.settingsDraft.provider,
                onSelect: { provider in
                    model.updateSettingsDraft { $0.provider = provider }
                }
            )
            if let error = model.settingsErrors[.provider] {
                Text(error)
                    .textStyle(Typography.fieldMessage, model.surface.danger)
                    .lineLimit(2)
            }
            if model.settingsDraft.usesACP {
                acpRows
            } else {
                httpRows
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// The HTTP providers: a URL and a key, then the two model ids.
    @ViewBuilder
    private var httpRows: some View {
        VStack(alignment: .leading, spacing: 10) {
            FormRow(
                model: model, icon: .grid,
                label: UIText.fieldEndpoint,
                hint: UIText.fieldEndpointHint,
                error: model.settingsErrors[.endpoint]
            ) {
                SettingsField(model: model) {
                    // The provider's own default is the placeholder, so the helper
                    // line does not repeat the URL under the field.
                    TextField(
                        SettingsDraft.defaultEndpoint(for: model.settingsDraft.provider), text: endpoint)
                        .font(.token(Typography.bodySmall))
                        .foregroundColor(model.surface.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            FormRow(
                model: model, icon: .shield,
                label: UIText.fieldAPIKey,
                hint: UIText.fieldAPIKeyHint,
                error: model.settingsErrors[.apiKey]
            ) {
                SettingsField(model: model) {
                    SecureField(UIText.fieldAPIKeyPlaceholder, text: apiKey)
                        .font(.token(Typography.bodySmall))
                        .foregroundColor(model.surface.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if model.settingsDraft.separateVisionModel {
                HStack(alignment: .top, spacing: UILayout.pad12) {
                    textModelRow
                    visionModelRow
                }
            } else {
                textModelRow
            }
        }
        .settingsGroup(model)
        VStack(alignment: .leading, spacing: UILayout.pad8) {
            HStack(spacing: UILayout.pad8) {
                Glyph(model: model, icon: .eye, points: 16, role: .muted)
                Text(UIText.fieldSeparateVisionModel)
                    .textStyle(SettingsStyle.label, model.surface.text)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: UILayout.pad4)
                FieldToggle(
                    surface: model.surface,
                    isOn: model.settingsDraft.separateVisionModel,
                    label: UIText.fieldSeparateVisionModelHint,
                    action: { separateVisionModel.wrappedValue.toggle() }
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(UIText.fieldSeparateVisionModelHint)
            if !model.settingsDraft.separateVisionModel {
                Text(UIText.fieldVisionUsesPrimary)
                    .textStyle(Typography.caption, model.surface.muted)
                    .padding(.leading, 24)
            }
            hairline.opacity(0.55)
            visionStatus
        }
        .settingsGroup(model)
    }

    /// The model row. While the separate-model switch is off this is the one id
    /// the app uses for chat and images alike, so it is named `Model`; with the
    /// switch on it becomes `Text model` beside its `Vision model` partner.
    private var textModelRow: some View {
        FormRow(
            model: model, icon: .chat,
            label: model.settingsDraft.separateVisionModel
                ? UIText.fieldTextModel
                : UIText.fieldModel,
            hint: nil,
            error: model.settingsErrors[.textModel]
        ) {
            SettingsField(model: model) {
                TextField(UIText.fieldTextModelPlaceholder, text: textModel)
                    .font(.token(Typography.bodySmall))
                    .foregroundColor(model.surface.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// Only rendered while the separate-model switch is on: one model is the
    /// default, and the vision field exists to name the exception.
    private var visionModelRow: some View {
        FormRow(
            model: model, icon: .eye,
            label: UIText.fieldVisionModel,
            hint: nil,
            error: model.settingsErrors[.visionModel]
        ) {
            SettingsField(model: model) {
                TextField(UIText.fieldVisionModelPlaceholder, text: visionModel)
                    .font(.token(Typography.bodySmall))
                    .foregroundColor(model.surface.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: Vision capability
    //
    // The record describes the SAVED configuration — it is keyed on the identity
    // the service reads from `workspace.settings`. The sheet paints it from the
    // cache; the two actions are the only way a request leaves the app, and the
    // probe arms itself with its cost warning first.

    private var visionRecord: VisionCapabilityRecord? {
        guard let record = model.visionRecord, !record.isExpired else { return nil }
        return record
    }

    private var visionStatusColour: SwiftCrossUI.Color {
        switch visionRecord?.capability {
        case .supported?: return model.surface.success
        case .unsupported?: return model.surface.accent
        default: return model.surface.muted
        }
    }

    /// "Not checked yet" and "unknown" are different facts: the first is a state
    /// nothing has asked about, the second is a check that came back without a
    /// verdict (a 404, a timeout, an answer that named no modality).
    private var visionStatusLabel: String {
        guard let record = visionRecord else { return UIText.visionNotChecked }
        switch record.capability {
        case .supported: return UIText.visionSupported
        case .unsupported: return UIText.visionUnsupported
        case .unknown: return UIText.visionUnknown
        }
    }

    private var visionSourceLabel: String? {
        guard let record = visionRecord else { return nil }
        switch record.source {
        case .metadata: return UIText.visionSourceMetadata
        case .syntheticProbe: return UIText.visionSourceProbe
        case .acpHandshake: return UIText.visionSourceACP
        }
    }

    /// The buttons may only act on the saved configuration: a draft that differs
    /// from it would test something other than what the screen shows.
    private var visionActionsEnabled: Bool {
        !model.visionBusy && !model.visionDraftDiffers
    }

    private var visionStatus: some View {
        VStack(alignment: .leading, spacing: UILayout.pad6) {
            if model.visionDraftDiffers {
                // The record describes the saved configuration; once the draft
                // leaves it, showing the old verdict would be a lie. Hide it and
                // say why, until the user saves.
                Text(UIText.visionStaleDraft)
                    .textStyle(Typography.fieldMessage, model.surface.muted)
                    .lineLimit(1)
            } else {
                HStack(spacing: UILayout.pad6) {
                    PanelFill(fill: visionStatusColour, radius: 3)
                        .frame(width: 6, height: 6)
                    Text(visionStatusLabel)
                        .textStyle(SettingsStyle.label, model.surface.text)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    if let source = visionSourceLabel {
                        Text(source)
                            .textStyle(Typography.fieldMessage, model.surface.muted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                if visionRecord?.capability == .unsupported,
                    !model.settingsDraft.usesACP,
                    !model.settingsDraft.separateVisionModel
                {
                    Text(UIText.visionSuggestSeparate)
                        .textStyle(Typography.caption, model.surface.muted)
                        .lineLimit(2)
                }
            }
            visionActions
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var visionActions: some View {
        if model.visionProbeArmed {
            // The warning takes its own line and the buttons theirs: beside the
            // text they were squeezed into "Se…" and "…".
            VStack(alignment: .leading, spacing: UILayout.pad6) {
                Text(UIText.visionTestWarning)
                    .textStyle(Typography.fieldMessage, model.surface.muted)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                HStack(spacing: UILayout.pad6) {
                    ActionButton(
                        surface: model.surface,
                        title: UIText.visionSendTestImage,
                        kind: .raised,
                        size: .small,
                        enabled: visionActionsEnabled,
                        action: {
                            model.visionProbeArmed = false
                            model.runVisionProbe()
                        }
                    )
                    ActionButton(
                        surface: model.surface, title: UIText.cancel, kind: .ghost, size: .small,
                        action: { model.visionProbeArmed = false }
                    )
                    Spacer(minLength: 0)
                }
            }
        } else {
            HStack(spacing: UILayout.pad6) {
                ActionButton(
                    surface: model.surface,
                    title: model.visionBusy
                        ? UIText.visionChecking
                        : (model.settingsDraft.usesACP ? UIText.visionCheckACP : UIText.visionCheck),
                    kind: .ghost,
                    size: .small,
                    enabled: visionActionsEnabled,
                    action: { model.checkVisionCapability() }
                )
                if !model.settingsDraft.usesACP {
                    ActionButton(
                        surface: model.surface,
                        title: UIText.visionTest,
                        kind: .ghost,
                        size: .small,
                        enabled: visionActionsEnabled,
                        action: { model.visionProbeArmed = true }
                    )
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: ACP agent profiles

    /// The agent-agnostic branch: pick a profile, edit the program it runs, add
    /// another. No endpoint, no key — the agent's own CLI signs in.
    @ViewBuilder
    private var acpRows: some View {
        VStack(alignment: .leading, spacing: 10) {
            FormRow(
                model: model, icon: .parts,
                label: UIText.acpAgent,
                hint: UIText.acpHint,
                error: model.settingsErrors[.acpAgents] ?? model.settingsErrors[.acpAgentId]
            ) {
                acpPicker
            }
            HStack(alignment: .top, spacing: UILayout.pad12) {
                FormRow(model: model, icon: .info, label: UIText.acpName, hint: nil, error: nil) {
                    SettingsField(model: model) {
                        TextField(UIText.acpNamePlaceholder, text: agent(\.name))
                            .font(.token(Typography.bodySmall))
                            .foregroundColor(model.surface.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                FormRow(model: model, icon: .code, label: UIText.acpCommand, hint: nil, error: nil) {
                    SettingsField(model: model) {
                        TextField(
                            UIText.acpCommandPlaceholder, text: agent(\.command)
                        )
                        .font(.token(Typography.bodySmall))
                        .foregroundColor(model.surface.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            HStack(alignment: .top, spacing: UILayout.pad12) {
                FormRow(model: model, icon: .parts, label: UIText.acpArgs, hint: nil, error: nil) {
                    SettingsField(model: model) {
                        TextField(UIText.acpArgsPlaceholder, text: agent(\.args))
                            .font(.token(Typography.bodySmall))
                            .foregroundColor(model.surface.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                FormRow(model: model, icon: .chat, label: UIText.acpModel, hint: nil, error: nil) {
                    SettingsField(model: model) {
                        TextField(UIText.acpModelPlaceholder, text: agent(\.model))
                            .font(.token(Typography.bodySmall))
                            .foregroundColor(model.surface.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            HStack(spacing: UILayout.pad12) {
                Button(action: { model.updateSettingsDraft { _ = $0.addAgent() } }) {
                    HStack(spacing: UILayout.pad6) {
                        Glyph(model: model, icon: .plus, points: 13, role: .muted)
                        Text(UIText.acpAddAgent)
                            .textStyle(Typography.buttonSmall, model.surface.text)
                            .lineLimit(1)
                        Spacer(minLength: UILayout.pad4)
                    }
                    .frame(
                        minWidth: addAgentWidth, maxWidth: addAgentWidth,
                        minHeight: UILayout.rowCompact, alignment: .leading)
                }
                .buttonStyle(.plain)
                .help(UIText.acpAddAgent)
                if model.settingsDraft.acpAgents.count > 1 {
                    Button(action: { model.updateSettingsDraft { $0.removeAgent($0.acpAgentID) } }) {
                        Text(UIText.acpRemoveAgent)
                            .textStyle(Typography.buttonSmall, model.surface.muted)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .help(UIText.acpRemoveAgent)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .settingsGroup(model)
        visionStatus.settingsGroup(model)
    }

    /// The saved profiles as a compact select list: name on top, the command it
    /// runs muted underneath, the selected one marked in ink.
    private var acpPicker: some View {
        VStack(spacing: UILayout.pad6) {
            ForEach(model.settingsDraft.acpAgents, id: \.id) { profile in
                Button(action: {
                    model.updateSettingsDraft { $0.selectAgent(profile.id) }
                }) {
                    HStack(spacing: UILayout.pad8) {
                        Glyph(
                            model: model,
                            icon: profile.id == model.settingsDraft.acpAgentID ? .check : .dot,
                            points: 13,
                            role: profile.id == model.settingsDraft.acpAgentID ? .ink : .muted)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(profile.displayName)
                                .textStyle(Typography.bodySmall, model.surface.text)
                                .lineLimit(1)
                            Text(profile.command)
                                .font(.token(Typography.monoStats))
                                .foregroundColor(model.surface.muted)
                                .lineLimit(1)
                        }
                        Spacer(minLength: UILayout.pad4)
                    }
                    .padding(.horizontal, UILayout.pad12)
                    .frame(
                        minWidth: contentWidth, maxWidth: contentWidth,
                        minHeight: UILayout.runningCardHeight, alignment: .leading
                    )
                    .background(
                        PanelFill(
                            fill: profile.id == model.settingsDraft.acpAgentID ? model.workspaceSelection : model.workspaceGlass,
                            radius: SettingsStyle.innerRadius
                        )
                    )
                }
                .buttonStyle(.plain)
                .help(profile.displayName)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A binding onto one text field of the selected profile.
    private func agent(_ keyPath: WritableKeyPath<ACPAgent, String>) -> Binding<String> {
        Binding(
            get: {
                guard let profile = model.settingsDraft.selectedAgent else { return "" }
                return profile[keyPath: keyPath]
            },
            set: { value in
                model.updateSettingsDraft { draft in
                    draft.updateSelectedAgent { $0[keyPath: keyPath] = value }
                }
            })
    }


    // MARK: Right column — generation limits

    private var generationColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(UIText.sectionGeneration)
                .textStyle(Typography.label, model.surface.muted)
            VStack(spacing: UILayout.pad8) {
                SliderRow(
                    model: model, icon: .layers, label: UIText.fieldMaxTokens,
                    value: "\(Display.grouped(Int(model.settingsDraft.maxTokens.rounded()))) \(UIText.tokensUnit)",
                    binding: maxTokensBinding, range: SettingsDraft.maxTokensRange, step: 512,
                    trackWidth: stepTrackWidth
                )
                limitDivider
                SliderRow(
                    model: model, icon: .clock,
                    label: UIText.fieldTimeout,
                    value: Display.seconds(Int(model.settingsDraft.timeoutSeconds.rounded())),
                    binding: timeoutBinding,
                    range: SettingsDraft.timeoutRange,
                    step: 30,
                    trackWidth: stepTrackWidth
                )
                limitDivider
                SliderRow(
                    model: model, icon: .rotateLeft,
                    label: UIText.fieldRepairRounds,
                    value: Display.rounds(Int(model.settingsDraft.repairRounds.rounded())),
                    binding: repairRoundsBinding,
                    range: SettingsDraft.repairRoundsRange,
                    step: 1,
                    trackWidth: stepTrackWidth
                )
                limitDivider
                SliderRow(
                    model: model, icon: .play,
                    label: UIText.fieldTurnBudget,
                    value: Display.seconds(Int(model.settingsDraft.turnBudgetSeconds.rounded())),
                    binding: turnBudgetBinding,
                    range: SettingsDraft.turnBudgetRange,
                    step: 30,
                    trackWidth: stepTrackWidth
                )
                limitDivider
                SliderRow(
                    model: model, icon: .triangle,
                    label: UIText.fieldMaxSTL,
                    value: Display.megabytesLimit(Int(model.settingsDraft.maxSTLMB.rounded())),
                    binding: maxSTLBinding,
                    range: SettingsDraft.maxSTLRange,
                    step: 1,
                    trackWidth: stepTrackWidth
                )
            }
            .settingsGroup(model)
            #if canImport(Gtk)
            HStack(spacing: UILayout.pad8) {
                Glyph(model: model, icon: .cube, points: 16, role: .muted)
                Text("3D renderer").textStyle(SettingsStyle.label, model.surface.text)
                Spacer()
                Text(model.settingsDraft.useGPU ? "GPU" : "CPU")
                    .textStyle(Typography.bodySmall, model.surface.muted)
                FieldToggle(
                    surface: model.surface, isOn: model.settingsDraft.useGPU,
                    label: "Use GPU for 3D rendering",
                    action: { model.updateSettingsDraft { $0.useGPU.toggle() } }
                )
            }
            .settingsGroup(model)
            .help("Use GPU when available. Turn off for CPU rendering.")
            #endif
            Text(UIText.storedLocally)
                .textStyle(Typography.caption, model.surface.muted)
                .padding(.leading, SettingsStyle.inset)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var limitDivider: some View {
        hairline.opacity(0.5).padding(.leading, 24)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: UILayout.pad8) {
            Glyph(model: model, icon: .code, points: 16, role: .muted)
            Text(model.settingsPath.count > 52 ? "settings.json" : model.settingsPath)
                .font(.token(Typography.caption))
                .foregroundColor(model.surface.muted)
                .lineLimit(1)
                .help(model.settingsPath)
            Spacer(minLength: UILayout.pad8)
            ActionButton(
                surface: model.surface,
                title: UIText.resetDefaults,
                kind: .ghost,
                size: .small,
                action: { model.resetSettingsDraft() }
            )
            ActionButton(
                surface: model.surface,
                title: UIText.cancel,
                kind: .ghost,
                size: .small,
                action: { model.cancelSettings() }
            )
            if model.settingsSaved {
                // Keep confirmation legible and in the same slot as Save.
                Text(UIText.saved)
                    .font(.token(ActionButton.Size.small.style))
                    .foregroundColor(model.surface.text)
                    .lineLimit(1)
                    .padding(.horizontal, Int(ActionButton.Size.small.horizontal))
                    .frame(
                        minHeight: ActionButton.Size.small.height,
                        maxHeight: ActionButton.Size.small.height
                    )
                    .background(
                        PanelFill(
                            fill: model.surface.accentSoft,
                            ring: model.surface.edgeChip,
                            radius: UILayout.controlRadius)
                    )
            } else {
                ActionButton(
                    surface: model.surface,
                    title: UIText.save,
                    kind: .primary,
                    size: .small,
                    enabled: model.settingsValid,
                    action: { model.saveSettings() }
                )
            }
        }
        .padding(.horizontal, UILayout.pad20)
        .frame(maxWidth: .infinity, minHeight: UILayout.sheetFooterHeight, maxHeight: UILayout.sheetFooterHeight)
    }

    // MARK: Bindings
    //
    // Every edit goes through `updateSettingsDraft`, so validation refreshes on
    // the same keystroke that changed the value.

    private var endpoint: Binding<String> {
        Binding(
            get: { model.settingsDraft.baseURL },
            set: { value in model.updateSettingsDraft { $0.baseURL = value } })
    }

    private var apiKey: Binding<String> {
        Binding(
            get: { model.settingsDraft.apiKey },
            set: { value in model.updateSettingsDraft { $0.apiKey = value } })
    }

    private var textModel: Binding<String> {
        Binding(
            get: { model.settingsDraft.textModel },
            set: { value in model.updateSettingsDraft { $0.textModel = value } })
    }

    private var visionModel: Binding<String> {
        Binding(
            get: { model.settingsDraft.visionModel },
            set: { value in model.updateSettingsDraft { $0.visionModel = value } })
    }

    /// The opt-in switch is a draft mutation rather than a plain assignment:
    /// turning it on prefills the vision id from the primary model.
    private var separateVisionModel: Binding<Bool> {
        Binding(
            get: { model.settingsDraft.separateVisionModel },
            set: { value in model.updateSettingsDraft { $0.setSeparateVisionModel(value) } })
    }

    private var timeoutBinding: Binding<Double> {
        Binding(
            get: { model.settingsDraft.timeoutSeconds },
            set: { value in model.updateSettingsDraft { $0.timeoutSeconds = value } })
    }

    private var maxTokensBinding: Binding<Double> {
        Binding(
            get: { model.settingsDraft.maxTokens },
            set: { value in model.updateSettingsDraft { $0.maxTokens = value } })
    }

    private var repairRoundsBinding: Binding<Double> {
        Binding(
            get: { model.settingsDraft.repairRounds },
            set: { value in model.updateSettingsDraft { $0.repairRounds = value } })
    }

    private var turnBudgetBinding: Binding<Double> {
        Binding(
            get: { model.settingsDraft.turnBudgetSeconds },
            set: { value in model.updateSettingsDraft { $0.turnBudgetSeconds = value } })
    }

    private var maxSTLBinding: Binding<Double> {
        Binding(
            get: { model.settingsDraft.maxSTLMB },
            set: { value in model.updateSettingsDraft { $0.maxSTLMB = value } })
    }
}

// MARK: - Form pieces

private enum SettingsStyle {
    static let label = FontStyle(size: 13, weight: .medium, lineHeight: 18)
    static let inset = 10
    static let radius = 11
    static let innerRadius = Int(UILayout.innerRadius(
        outer: Double(radius), padding: Double(inset), standalone: Metrics.radiusControl
    ).rounded())
}

private extension View {
    func settingsGroup(_ model: AppModel) -> some View {
        self.padding(SettingsStyle.inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PanelFill(fill: model.workspaceGroup, radius: SettingsStyle.radius))
    }
}

private struct SettingsField<Content: View>: View {
    let model: AppModel
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(.horizontal, UILayout.pad8)
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            .background(PanelFill(fill: model.workspaceGlass, ring: model.surface.hairline, radius: SettingsStyle.innerRadius))
            .fieldFocusRing()
    }
}

/// Keep the neutral track and bright knob distinct over either glass tint.
/// Clay marks the on state, in addition to the knob changing sides.
struct FieldToggle: View {
    let surface: Surface
    let isOn: Bool
    /// The tooltip (the row shows its own label).
    var label: String = ""
    let action: () -> Void

    static let width: Double = 34
    static let height: Double = 20
    private static let knob: Double = 16
    private static let inset = (height - knob) / 2
    private static let trackRadius = Int(height / 2)
    private static let knobRadius = Int(UILayout.innerRadius(
        outer: height / 2, padding: inset, standalone: knob / 2
    ).rounded())

    private var offTrack: SwiftCrossUI.Color {
        Color(token: surface.isDark ? Palette.white.opacity(0.29) : Palette.black.opacity(0.30))
    }
    var body: some View {
        Button(action: action) {
            ZStack(alignment: .leading) {
                PanelFill(fill: isOn ? surface.accent : offTrack, radius: FieldToggle.trackRadius)
                    .frame(width: FieldToggle.width, height: FieldToggle.height)
                PanelFill(fill: Color(token: Palette.white), ring: surface.hairline, radius: FieldToggle.knobRadius)
                    .frame(width: FieldToggle.knob, height: FieldToggle.knob)
                    .padding(
                        .leading,
                        isOn
                            ? Int(FieldToggle.width - FieldToggle.knob - FieldToggle.inset)
                            : Int(FieldToggle.inset))
            }
            .frame(width: FieldToggle.width, height: FieldToggle.height)
        }
        .buttonStyle(.plain)
        .help(label)
    }
}

/// A labelled control with an optional helper line and an inline error.
struct FormRow<Content: View>: View {
    let model: AppModel
    let icon: Icon
    let label: String
    var hint: String?
    var error: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: UILayout.pad4) {
            HStack(spacing: UILayout.pad8) {
                Glyph(model: model, icon: icon, points: 16, role: .muted)
                Text(label)
                    .textStyle(SettingsStyle.label, model.surface.text)
                    .lineLimit(1)
            }
            content()
            if let error {
                Text(error)
                    .textStyle(Typography.fieldMessage, model.surface.danger)
                    .lineLimit(2)
            } else if let hint {
                Text(hint)
                    .textStyle(Typography.caption, model.surface.muted)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// Adjust limits one step at a time, retaining the meter as a readout.
struct SliderRow: View {
    let model: AppModel
    let icon: Icon
    let label: String
    let value: String
    let binding: Binding<Double>
    let range: ClosedRange<Double>
    let step: Double
    var trackWidth: Double = UILayout.meterTrackWidth

    private var fraction: Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return (binding.wrappedValue - range.lowerBound) / span
    }

    private func nudge(_ delta: Double) -> Double {
        min(max(binding.wrappedValue + delta, range.lowerBound), range.upperBound)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: UILayout.pad4) {
            HStack(spacing: UILayout.pad8) {
                Glyph(model: model, icon: icon, points: 16, role: .muted)
                Text(label).textStyle(SettingsStyle.label, model.surface.text).lineLimit(1)
                Spacer(minLength: UILayout.pad4)
                Text(value)
                    .font(.token(Typography.bodySmall).tabularDigits())
                    .foregroundColor(model.surface.text)
                    .lineLimit(1)
            }
            HStack(spacing: UILayout.pad8) {
                StepButton(
                    model: model, icon: .minus, label: UIText.decrease(label),
                    enabled: binding.wrappedValue > range.lowerBound,
                    action: { binding.wrappedValue = nudge(-step) }
                )
                MeterBar(surface: model.surface, fraction: fraction, width: trackWidth)
                StepButton(
                    model: model, icon: .plus, label: UIText.increase(label),
                    enabled: binding.wrappedValue < range.upperBound,
                    action: { binding.wrappedValue = nudge(step) }
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One end of a stepper: an ink-outlined 32 pt tile with a crisp − or +.
struct StepButton: View {
    let model: AppModel
    let icon: Icon
    let label: String
    let enabled: Bool
    @State private var hovering = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Glyph(model: model, icon: icon, points: 14, role: .ink)
                .frame(width: UILayout.stepButton, height: UILayout.stepButton)
                .background(
                    PanelFill(
                        fill: hovering && enabled ? model.workspaceSelection : model.workspaceGlass,
                        ring: model.surface.hairline, radius: SettingsStyle.innerRadius)
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .help(label)
        .opacity(enabled ? 1 : Metrics.disabledOpacity)
    }
}

/// The track a stepper row is measured against: a rounded rail in the quiet
/// track colour with the filled part in clay. Its width is fixed by the sheet's
/// own column, so the fill is a plain fraction of that width.
struct MeterBar: View {
    let surface: Surface
    let fraction: Double
    var width: Double = UILayout.meterTrackWidth

    var body: some View {
        let clamped = min(max(fraction, 0), 1)
        let track = 4.0
        let filled = max(track, (clamped * width).rounded())
        return ZStack(alignment: .leading) {
            PanelFill(fill: surface.hairline, radius: 2)
                .frame(width: width, height: track)
            PanelFill(fill: surface.accent, radius: 2)
                .frame(width: filled, height: track)
        }
        .frame(width: width, height: track)
    }
}

// MARK: - About

struct AboutPopover: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: UILayout.pad12) {
            HStack(spacing: UILayout.pad8) {
                Image(model.icons.brand(points: UILayout.brandTile, surface: model.surface))
                VStack(alignment: .leading, spacing: 0) {
                    Text(UIText.appName)
                        .textStyle(Typography.buttonLarge, model.surface.text)
                        .lineLimit(1)
                    Text(UIText.aboutTagline)
                        .textStyle(Typography.caption, model.surface.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: UILayout.pad8)
                StatPill(model: model, icon: nil, text: UIText.version)
            }
            PanelFill(fill: model.surface.hairline, radius: 0)
                .frame(maxWidth: .infinity, minHeight: Metrics.borderWidth, maxHeight: Metrics.borderWidth)
            Text(UIText.aboutBody)
                .textStyle(Typography.bodySmall, model.surface.text)
                .multilineTextAlignment(.leading)
            HStack(spacing: UILayout.pad6) {
                Text(UIText.aboutData)
                    .sectionLabel(model.surface)
                Text(model.dataPath)
                    .font(.token(Typography.caption))
                    .foregroundColor(model.surface.muted)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .padding(UILayout.pad16)
        .frame(width: UILayout.popoverWidth, alignment: .leading)
        .background(
            PanelFill(fill: model.surface.raised, ring: model.surface.edgeSurface, radius: UILayout.panelRadius)
        )
    }
}

// MARK: - Modal keyboard focus

extension View {
    /// Hands the keyboard to the modal sheet when it is created. A no-op off
    /// GTK, where the toolkit's modal presentation already takes focus.
    ///
    /// The composer keeps the keyboard focus when the sheet opens over it — the
    /// sheet paints a scrim but GTK has no reason to move the focus — so a
    /// keystroke typed at the sheet would land in the chat draft behind it.
    @ViewBuilder
    func sheetFocused() -> some View {
        #if canImport(Gtk)
            self.inspect(.onCreate) { (widget: Gtk.Widget) in
                SheetCardFocus.grab(widget)
            }
        #else
            self
        #endif
    }
}

/// The one focus grab a modal sheet makes.
@MainActor
enum SheetCardFocus {
    /// Attempts before giving up: about a second, the same budget
    /// `ComposerFocus` spends, and more than enough for the backend to have
    /// attached the widget to its window.
    static let attemptLimit = 12
    /// Gap between attempts.
    static let settleDelay: UInt32 = 80

    #if canImport(Gtk)
        /// The card waiting for the keyboard, held with a GLib reference so the
        /// retry can never touch a destroyed widget: an unref'd widget reports no
        /// root, which is how the retry notices the sheet has closed.
        private static var pending: UnsafeMutablePointer<GtkWidget>?
        private static var attempts = 0
        private static var scheduled = false

        /// `true` while an attempt is still queued.
        static var isWaiting: Bool { scheduled && pending != nil }

        /// Makes the sheet's own container focusable and asks for the keyboard.
        /// The container is the one widget that is always there: with it focused
        /// no field is active, so typing selects nothing and edits nothing until
        /// the user clicks or tabs into a field.
        static func grab(_ widget: AnyObject) {
            guard let widget = widget as? Gtk.Widget else { return }
            let pointer = widget.widgetPointer
            gtk_widget_set_focusable(pointer, 1)
            // The card is also the modal Tab ring's scope (`SheetFocus`).
            SheetFocus.registerSheet(pointer)
            finish()
            g_object_ref(UnsafeMutableRawPointer(pointer))
            pending = pointer
            attempts = 0
            guard !scheduled else { return }
            scheduled = true
            _ = g_timeout_add(settleDelay, sheetCardFocusCallback, nil)
        }

        /// One attempt: grab while the card is rooted in a window and nothing
        /// inside it holds the focus already.
        static func apply() {
            attempts += 1
            guard let pointer = pending else {
                scheduled = false
                return
            }
            guard let root = gtk_widget_get_root(pointer) else {
                // The sheet closed (or was never attached): let it go.
                finish()
                return
            }
            let window = UnsafeMutableRawPointer(root).assumingMemoryBound(to: GtkWindow.self)
            let focus = gtk_window_get_focus(window)
            if let focus, focus != pointer, gtk_widget_is_ancestor(focus, pointer) != 0 {
                // A field inside the sheet has the keyboard: done.
                finish()
                return
            }
            if focus != pointer {
                gtk_widget_grab_focus(pointer)
            }
            if gtk_window_get_focus(window) == pointer || attempts >= attemptLimit {
                finish()
            }
        }

        /// Releases the held reference and stops the retry.
        private static func finish() {
            if let old = pending {
                g_object_unref(UnsafeMutableRawPointer(old))
            }
            pending = nil
            scheduled = false
        }
    #else
        static var isWaiting: Bool { false }
        static func grab(_ widget: AnyObject) {}
    #endif
}

#if canImport(Gtk)
    /// The GLib timeout that retries the modal grab. Returning `1` keeps the
    /// source alive for another turn.
    private func sheetCardFocusCallback(_ data: gpointer?) -> gboolean {
        var keepGoing: gboolean = 1
        MainActor.assumeIsolated {
            SheetCardFocus.apply()
            keepGoing = SheetCardFocus.isWaiting ? 1 : 0
        }
        return keepGoing
    }
#endif
