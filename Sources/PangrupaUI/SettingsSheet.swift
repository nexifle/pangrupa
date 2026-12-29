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

    var body: some View {
        VStack(spacing: 0) {
            header
            hairline
            HStack(alignment: .top, spacing: Int(UILayout.sheetColumnGap)) {
                providerColumn
                    .frame(width: columnWidth, alignment: .topLeading)
                generationColumn
                    .frame(width: columnWidth, alignment: .topLeading)
            }
            .padding(UILayout.pad20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            hairline
            footer
        }
        .frame(width: sheetWidth, height: sheetHeight)
        .background(
            PanelFill(fill: model.surface.raised, ring: model.surface.edgeSurface, radius: UILayout.panelRadius)
        )
        .onSubmit { model.saveSettings() }
        // The keyboard must land on the sheet, not on the composer behind the
        // scrim: a keystroke meant for a field here would edit the chat draft.
        .sheetFocused()
    }

    // MARK: Sizes

    /// The design's 820 × 560 card on a wide window. Below that the card pulls
    /// in by 12 pt a side so the scrim still shows and the sheet never hangs off
    /// the window — the tabbed layout opens it in an 820 pt window.
    private var sheetWidth: Double {
        min(UILayout.sheetWidth, max(SettingsSheet.minSheetWidth, model.windowWidth - Double(UILayout.pad12 * 2)))
    }

    /// Below this the two columns stop fitting their own controls (the 2 × 2
    /// provider grid and the meter tracks are the widest).
    private static let minSheetWidth: Double = 680

    /// The card's height: the design's 820 × 620 (docs/ux.md §3.6) when the
    /// window allows, pulled in by 12 pt a side on a shorter one. The extra 60 pt
    /// over the generation column alone pays for the vision row (switch + status
    /// + the two explicit actions).
    private var sheetHeight: Double {
        min(SettingsSheet.maxSheetHeight, max(480, model.windowHeight - Double(UILayout.pad12 * 2)))
    }

    private static let maxSheetHeight: Double = 620
    /// One column: the sheet less its padding and the gap between the columns.
    private var columnWidth: Double {
        ((sheetWidth - Double(UILayout.pad20 * 2) - UILayout.sheetColumnGap) / 2).rounded(.down)
    }

    /// A stepper row's meter: the column less the two step tiles and their gaps.
    private var stepTrackWidth: Double {
        columnWidth - 2 * (UILayout.stepButton + Double(UILayout.pad8))
    }

    /// The hero's meter: the same, inside the card's own padding.
    private var heroTrackWidth: Double {
        columnWidth - Double(UILayout.pad12 * 2) - 2 * (UILayout.stepButton + Double(UILayout.pad8))
    }

    /// The `Add agent` button's target width: the column less room for the
    /// `Remove agent` action beside it.
    private var addAgentWidth: Double {
        max(120, columnWidth - 118)
    }
    // MARK: Header

    private var header: some View {
        HStack(spacing: UILayout.pad12) {
            PanelFill(
                fill: model.surface.accentFill,
                ring: nil,
                radius: UILayout.tileRadius
            )
            .overlay {
                Glyph(model: model, icon: .gear, points: 18, role: .onAccent)
            }
            .frame(width: UILayout.settingsIconTile, height: UILayout.settingsIconTile)

            VStack(alignment: .leading, spacing: 0) {
                Text(UIText.settings)
                    .textStyle(Typography.sectionTitle, model.surface.text)
                    .lineLimit(1)
                Text(UIText.settingsSubtitle)
                    .textStyle(Typography.caption, model.surface.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: UILayout.pad8)
            StatPill(
                model: model,
                icon: nil,
                text: model.settingsDraft.providerSummary,
                dot: model.surface.success
            )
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
        .background(model.surface.surface)
    }

    private var hairline: some View {
        PanelFill(fill: model.surface.hairline, radius: 0)
            .frame(maxWidth: .infinity, minHeight: Metrics.borderWidth, maxHeight: Metrics.borderWidth)
    }

    // MARK: Left column — the provider

    private var providerColumn: some View {
        VStack(alignment: .leading, spacing: UILayout.pad12) {
            // The section caps *are* the provider's label — a second "Provider"
            // caption under them only said the same thing twice.
            Text(UIText.settingsSectionProviderCaps)
                .sectionLabel(model.surface)
            SegmentedChoice(
                surface: model.surface,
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
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// The HTTP providers: a URL and a key, then the two model ids.
    @ViewBuilder
    private var httpRows: some View {
        FormRow(
            surface: model.surface,
            label: UIText.fieldEndpoint,
            hint: UIText.fieldEndpointHint,
            error: model.settingsErrors[.endpoint]
        ) {
            FieldSurface(surface: model.surface) {
                // The provider's own default is the placeholder, so the helper
                // line does not repeat the URL under the field.
                TextField(
                    SettingsDraft.defaultEndpoint(for: model.settingsDraft.provider), text: endpoint)
                    .font(.token(Typography.body))
                    .foregroundColor(model.surface.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        FormRow(
            surface: model.surface,
            label: UIText.fieldAPIKey,
            hint: UIText.fieldAPIKeyHint,
            error: model.settingsErrors[.apiKey]
        ) {
            FieldSurface(surface: model.surface) {
                SecureField(UIText.fieldAPIKeyPlaceholder, text: apiKey)
                    .font(.token(Typography.body))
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
        // One model is the default; a second is a deliberate opt-in, so the
        // vision field only exists while the switch is on. The caption sits on
        // its own line — beside the label it squeezed into "Images use the text
        // mo…" at the column's 374 pt.
        VStack(alignment: .leading, spacing: UILayout.pad6) {
            HStack(spacing: UILayout.pad8) {
                Text(UIText.fieldSeparateVisionModel)
                    .textStyle(Typography.fieldLabel, model.surface.text)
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
                    .textStyle(Typography.fieldMessage, model.surface.muted)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        visionStatus
    }

    /// The model row. While the separate-model switch is off this is the one id
    /// the app uses for chat and images alike, so it is named `Model`; with the
    /// switch on it becomes `Text model` beside its `Vision model` partner.
    private var textModelRow: some View {
        FormRow(
            surface: model.surface,
            label: model.settingsDraft.separateVisionModel
                ? UIText.fieldTextModel
                : UIText.fieldModel,
            hint: nil,
            error: model.settingsErrors[.textModel]
        ) {
            FieldSurface(surface: model.surface) {
                TextField(UIText.fieldTextModelPlaceholder, text: textModel)
                    .font(.token(Typography.body))
                    .foregroundColor(model.surface.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// Only rendered while the separate-model switch is on: one model is the
    /// default, and the vision field exists to name the exception.
    private var visionModelRow: some View {
        FormRow(
            surface: model.surface,
            label: UIText.fieldVisionModel,
            hint: nil,
            error: model.settingsErrors[.visionModel]
        ) {
            FieldSurface(surface: model.surface) {
                TextField(UIText.fieldVisionModelPlaceholder, text: visionModel)
                    .font(.token(Typography.body))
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
                        .textStyle(Typography.fieldLabel, model.surface.text)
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
                        .textStyle(Typography.fieldMessage, model.surface.muted)
                        .lineLimit(1)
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
        FormRow(
            surface: model.surface,
            label: UIText.acpAgent,
            hint: UIText.acpHint,
            error: model.settingsErrors[.acpAgents] ?? model.settingsErrors[.acpAgentId]
        ) {
            acpPicker
        }
        HStack(alignment: .top, spacing: UILayout.pad12) {
            FormRow(surface: model.surface, label: UIText.acpName, hint: nil, error: nil) {
                FieldSurface(surface: model.surface) {
                    TextField(UIText.acpNamePlaceholder, text: agent(\.name))
                        .font(.token(Typography.body))
                        .foregroundColor(model.surface.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            FormRow(surface: model.surface, label: UIText.acpCommand, hint: nil, error: nil) {
                FieldSurface(surface: model.surface) {
                    TextField(
                        UIText.acpCommandPlaceholder, text: agent(\.command)
                    )
                    .font(.token(Typography.body))
                    .foregroundColor(model.surface.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        HStack(alignment: .top, spacing: UILayout.pad12) {
            FormRow(surface: model.surface, label: UIText.acpArgs, hint: nil, error: nil) {
                FieldSurface(surface: model.surface) {
                    TextField(UIText.acpArgsPlaceholder, text: agent(\.args))
                        .font(.token(Typography.body))
                        .foregroundColor(model.surface.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            FormRow(surface: model.surface, label: UIText.acpModel, hint: nil, error: nil) {
                FieldSurface(surface: model.surface) {
                    TextField(UIText.acpModelPlaceholder, text: agent(\.model))
                        .font(.token(Typography.body))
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
        visionStatus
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
                        minWidth: columnWidth, maxWidth: columnWidth,
                        minHeight: UILayout.runningCardHeight, alignment: .leading
                    )
                    .background(
                        Group {
                            if profile.id == model.settingsDraft.acpAgentID {
                                Wash(surface: model.surface, radius: UILayout.controlRadius)
                            } else {
                                PanelFill(
                                    fill: model.surface.raised, ring: model.surface.edgeCard,
                                    radius: UILayout.controlRadius)
                            }
                        }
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
        VStack(alignment: .leading, spacing: UILayout.pad12) {
            Text(UIText.settingsSectionGenerationCaps)
                .sectionLabel(model.surface)
            maxTokensHero
            SliderRow(
                model: model,
                label: UIText.fieldTimeout,
                value: Display.seconds(Int(model.settingsDraft.timeoutSeconds.rounded())),
                binding: timeoutBinding,
                range: SettingsDraft.timeoutRange,
                step: 30,
                trackWidth: stepTrackWidth
            )
            SliderRow(
                model: model,
                label: UIText.fieldRepairRounds,
                value: Display.rounds(Int(model.settingsDraft.repairRounds.rounded())),
                binding: repairRoundsBinding,
                range: SettingsDraft.repairRoundsRange,
                step: 1,
                trackWidth: stepTrackWidth
            )
            SliderRow(
                model: model,
                label: UIText.fieldTurnBudget,
                value: Display.seconds(Int(model.settingsDraft.turnBudgetSeconds.rounded())),
                binding: turnBudgetBinding,
                range: SettingsDraft.turnBudgetRange,
                step: 30,
                trackWidth: stepTrackWidth
            )
            SliderRow(
                model: model,
                label: UIText.fieldMaxSTL,
                value: Display.megabytesLimit(Int(model.settingsDraft.maxSTLMB.rounded())),
                binding: maxSTLBinding,
                range: SettingsDraft.maxSTLRange,
                step: 1,
                trackWidth: stepTrackWidth
            )
            #if canImport(Gtk)
            HStack(spacing: UILayout.pad8) {
                Text("3D renderer").textStyle(Typography.fieldLabel, model.surface.text)
                Spacer()
                Text(model.settingsDraft.useGPU ? "GPU" : "CPU")
                    .textStyle(Typography.fieldLabel, model.surface.muted)
                FieldToggle(
                    surface: model.surface, isOn: model.settingsDraft.useGPU,
                    label: "Use GPU for 3D rendering",
                    action: { model.updateSettingsDraft { $0.useGPU.toggle() } }
                )
            }
            .help("Use GPU when available. Turn off for CPU rendering.")
            #endif
            // docs/ux.md §3.6: the one caption the column ends on.
            Text(UIText.storedLocally)
                .textStyle(Typography.fieldMessage, model.surface.muted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// The one number the column exists for: the token ceiling, washed, with
    /// its own stepper. It replaces the separate Max tokens row, so the value
    /// is never shown twice.
    private var maxTokensHero: some View {
        VStack(alignment: .leading, spacing: UILayout.pad8) {
            LimitLabelRow(
                surface: model.surface,
                label: UIText.fieldMaxTokens,
                value: Display.grouped(Int(model.settingsDraft.maxTokens.rounded())),
                unit: UIText.tokensUnit,
                valueStyle: Typography.title
            )
            HStack(spacing: UILayout.pad8) {
                StepButton(
                    model: model, icon: .minus, label: UIText.decrease(UIText.fieldMaxTokens),
                    enabled: model.settingsDraft.maxTokens > SettingsDraft.maxTokensRange.lowerBound,
                    action: { maxTokensBinding.wrappedValue = stepValue(maxTokensBinding.wrappedValue, by: -512, range: SettingsDraft.maxTokensRange) }
                )
                MeterBar(
                    surface: model.surface,
                    fraction: model.settingsDraft.maxTokens / SettingsDraft.maxTokensRange.upperBound,
                    width: heroTrackWidth
                )
                StepButton(
                    model: model, icon: .plus, label: UIText.increase(UIText.fieldMaxTokens),
                    enabled: model.settingsDraft.maxTokens < SettingsDraft.maxTokensRange.upperBound,
                    action: { maxTokensBinding.wrappedValue = stepValue(maxTokensBinding.wrappedValue, by: 512, range: SettingsDraft.maxTokensRange) }
                )
            }
        }
        .padding(UILayout.pad12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            PanelFill(fill: model.surface.accentSoft, ring: model.surface.edgeChip, radius: UILayout.controlRadius)
        )
    }

    /// One nudge of a limit, kept inside its range.
    private func stepValue(_ value: Double, by delta: Double, range: ClosedRange<Double>) -> Double {
        min(max(value + delta, range.lowerBound), range.upperBound)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: UILayout.pad8) {
            Text(UIText.settingsPathLabelCaps)
                .sectionLabel(model.surface)
                .lineLimit(1)
            Text(model.settingsPath)
                .font(.token(Typography.caption))
                .foregroundColor(model.surface.muted)
                .lineLimit(1)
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
                size: .medium,
                action: { model.cancelSettings() }
            )
            if model.settingsSaved {
                // The acknowledgement is a **confirmation**, not a disabled
                // Save (`docs/design.md` §5 `Button`, "Disabled labels and
                // confirmation pills"): a disabled pill fades its label with
                // `disabledOpacity` (0.45) and measured 1.47:1. `text` on the
                // soft clay wash is 8.0:1 over `raised`, 7.29:1 over `surface`,
                // and reads as a state rather than as an action. It is a plain
                // `Text`, so there is nothing to hit; the geometry is the
                // medium button's, so the footer does not move when the label
                // changes.
                Text(UIText.saved)
                    .font(.token(ActionButton.Size.medium.style))
                    .foregroundColor(model.surface.text)
                    .lineLimit(1)
                    .padding(.horizontal, Int(ActionButton.Size.medium.horizontal))
                    .frame(
                        minHeight: ActionButton.Size.medium.height,
                        maxHeight: ActionButton.Size.medium.height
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
                    size: .medium,
                    enabled: model.settingsValid,
                    action: { model.saveSettings() }
                )
                // Focus ring comes from ActionButton `.primary`: kind-based —
                // the `inkFill` inner frame, a band inside the pill's own ink
                // at -5px.
            }
        }
        .padding(.horizontal, UILayout.pad20)
        .frame(maxWidth: .infinity, minHeight: UILayout.sheetFooterHeight, maxHeight: UILayout.sheetFooterHeight)
        .background(model.surface.surface)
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

/// The form-row pieces: the labelled control, then the limit rows the generation
/// column is built from.
///
/// The on/off switch, drawn from the palette: the toolkit's own switch paints in
/// the system accent, so the track is the quiet `track` when off and clay when
/// on, with a raised knob at the leading or trailing end. 34 × 20, 16 pt knob.
struct FieldToggle: View {
    let surface: Surface
    let isOn: Bool
    /// The tooltip (the row shows its own label).
    var label: String = ""
    let action: () -> Void

    static let width: Double = 34
    static let height: Double = 20
    private static let knob: Double = 16
    private static let inset: Double = 2
    private static let trackRadius: Int = 10
    private static let knobRadius: Int = 8

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .leading) {
                PanelFill(fill: isOn ? surface.accent : surface.track, radius: FieldToggle.trackRadius)
                    .frame(width: FieldToggle.width, height: FieldToggle.height)
                PanelFill(fill: surface.raised, ring: surface.edgeCard, radius: FieldToggle.knobRadius)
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
    let surface: Surface
    let label: String
    var hint: String?
    var error: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: UILayout.pad6) {
            Text(label)
                .textStyle(Typography.fieldLabel, surface.text)
                .lineLimit(1)
            content()
            if let error {
                Text(error)
                    .textStyle(Typography.fieldMessage, surface.danger)
                    .lineLimit(2)
            } else if let hint {
                Text(hint)
                    .textStyle(Typography.fieldMessage, surface.muted)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// The label row of a limit: the name on the left, the value on the right of
/// the column. Both are inflexible on purpose — this toolkit hands a flexible
/// child an equal share of the row rather than the remainder, which is what
/// squeezed "Max tokens" into "Max toke…" — so the `Spacer` takes the slack and
/// the row fills the column.
struct LimitLabelRow: View {
    let surface: Surface
    let label: String
    let value: String
    var unit: String? = nil
    var valueStyle: FontStyle = Typography.sectionTitle

    var body: some View {
        HStack(alignment: .center, spacing: UILayout.pad8) {
            Text(label)
                .textStyle(Typography.fieldLabel, surface.text)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: UILayout.pad4)
            Text(value)
                .font(.token(valueStyle).tabularDigits())
                .foregroundColor(surface.text)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            if let unit {
                Text(unit)
                    .textStyle(Typography.caption, surface.muted)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// minus, the clay-filled track, plus, with the value in big tabular figures on
/// the right. The toolkit's slider is drawn in the system accent, so the limit
/// is nudged one step at a time instead. Every target is a 32 pt tile.
struct SliderRow: View {
    let model: AppModel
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
        VStack(alignment: .leading, spacing: UILayout.pad6) {
            LimitLabelRow(surface: model.surface, label: label, value: value)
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
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Glyph(model: model, icon: icon, points: 14, role: .ink)
                .frame(width: UILayout.stepButton, height: UILayout.stepButton)
                .background(
                    PanelFill(
                        fill: model.surface.raised, ring: model.surface.edgeSurface,
                        radius: UILayout.controlRadius)
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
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
        let track = Double(UILayout.pad6)
        let filled = max(track, (clamped * width).rounded())
        return ZStack(alignment: .leading) {
            PanelFill(fill: surface.track, radius: 3)
                .frame(width: width, height: track)
            PanelFill(fill: surface.accent, radius: 3)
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
