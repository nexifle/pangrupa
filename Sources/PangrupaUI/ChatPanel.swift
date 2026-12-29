// Pangrupa — the conversation panel: header, transcript, banners and composer.
// Messages flow directly over the navigator material; only the prompt and
// expandable code need their own backgrounds.

import PangrupaCore
import PangrupaDesign
import SwiftCrossUI

extension View {
    /// Installed on the window's root so Escape also works when chat is hidden.
    @MainActor
    func workspaceGestures(_ model: AppModel) -> some View {
        attachGestures(
            paste: { model.pasteClipboardImage() },
            drop: { url in
                if !model.chatVisible { model.toggleChat() }
                model.attach(url: url)
            },
            dismiss: {
                // Modules first: a sheet sits over everything else. Escape is
                // Cancel, never Save — `cancelSettings` drops the draft.
                switch model.overlay {
                case .settings:
                    model.cancelSettings()
                    return true
                case .none:
                    break
                default:
                    // The About card and the two popovers close on Escape. There
                    // is no attach sheet: the paperclip opens the operating
                    // system's own file chooser, which owns its Escape.
                    model.closeOverlay()
                    return true
                }
                if model.viewMenuOpen {
                    model.viewMenuOpen = false
                    return true
                }
                if model.exportOpen {
                    model.exportOpen = false
                    return true
                }
                if model.inspectorOpen {
                    model.toggleInspector()
                    return true
                }
                return false
            },
            modal: SheetFocusState.isModal(model.overlay)
        )
    }
}
struct ChatPanel: View {
    @Bindable var model: AppModel
    /// The toolkit's open-file action: the fallback the picker takes where the
    /// platform dialog is not ours to build (see `ImagePicker`).
    @Environment(\.chooseFile) var chooseFile

    var body: some View {
        VStack(spacing: 0) {
            header
            transcript
            if let banner = model.banner, banner != ChatBanner(message: UIText.noKeyBanner, openSettings: true) {
                BannerView(model: model, banner: banner)
            } else if !model.hasAPIKey && !model.isRunning {
                APIKeyAction(model: model)
            }
            // The suggestion cards are the empty transcript's whole content, so
            // they only come back above the composer when a transcript exists
            // without a user turn yet.
            if model.showsSuggestions, !model.transcriptItems.isEmpty { suggestions }
            if let notice = model.notice { noticeRow(notice) }
            composer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(model.workspacePane)
    }

    // MARK: Attaching

    /// Opens the file chooser: the operating system's own dialog, filtered to the
    /// photos and STLs the composer takes, more than one at a time.
    private func chooseFiles() {
        ImagePicker.choose(
            fallback: { await chooseFile(title: UIText.attachTitle, defaultButtonLabel: UIText.attachConfirm) }
        ) { urls in
            model.attach(urls: urls)
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 0) {
            hairline
            HStack(spacing: 8) {
                Text("Conversation").textStyle(Typography.label, model.surface.text)
                Spacer(minLength: 0)
                Text(subtitle).textStyle(Typography.caption, model.surface.muted)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 40, maxHeight: 40)
        }
    }

    private var subtitle: String {
        let count = model.messages.filter { $0.role == .user }.count
        if count == 0 { return UIText.noTurnsYet }
        return count == 1 ? "1 turn" : "\(count) turns"
    }

    private var hairline: some View {
        PanelFill(fill: model.surface.hairline, radius: 0)
            .frame(maxWidth: .infinity, minHeight: Metrics.borderWidth, maxHeight: Metrics.borderWidth)
    }

    // MARK: Transcript

    private var transcript: some View {
        Group {
            if model.transcriptItems.isEmpty {
                emptyTranscript
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: UILayout.pad12) {
                        ForEach(model.transcriptItems) { item in
                            TranscriptRow(model: model, item: item)
                        }
                    }
                    .padding(.horizontal, 15)
                    .padding(.top, 6)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.bottom, UILayout.pad20)
                }
                .transcriptScroller()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // The scrolled content ends a quiet 8 pt above the composer tray, so the
        // row the clip cuts is never flush against the tray's edge.
        .padding(.bottom, UILayout.pad8)
        // A new row — the pending bubble, the running slot, another part —
        // brings the transcript to the latest turn. The key names the part, the
        // count and whether a turn is running: switching parts can swap one row
        // for another without changing the count, and the reply replaces the
        // running slot with itself, so the count alone did not see it arrive.
        // A reply landing in the slot it already had follows only a reader who
        // is at the bottom; a reader who scrolled up to read history is not
        // pulled away. The scroll is never locked, so the history stays one
        // wheel away.
        .onChange(of: transcriptKey, initial: true) {
            TranscriptScroll.follow(for: transcriptKey)
        }
    }

    private var transcriptKey: TranscriptKey {
        TranscriptScroll.rowKey(model)
    }

    private var emptyTranscript: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: UILayout.pad12) {
                Text(UIText.suggestionCaps)
                    .sectionLabel(model.surface)
                    .lineLimit(1)
                suggestionCards
                Text(UIText.transcriptEmptyCaption)
                    .textStyle(Typography.caption, model.surface.muted)
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// The three cards, in the one style the empty transcript and the composer
    /// fallback share.
    private var suggestionCards: some View {
        VStack(spacing: UILayout.pad8) {
            ForEach(Suggestions.all, id: \.prompt) { suggestion in
                SuggestionCard(
                    model: model,
                    title: suggestion.label,
                    hint: suggestion.prompt,
                    action: { pick(suggestion) }
                )
            }
        }
    }

    /// A suggestion fills the composer and nothing else: no part is started
    /// until Send, so a click that was only meant to see the prompt never leaves
    /// an empty `New part` row behind (the first send creates the part).
    /// The caret and the keyboard follow the fill to the end of the prompt
    /// (`ComposerFocus.armCaret`), so the field shows the tail of what it was
    /// given rather than its head cut off at the right edge, and Return sends.
    private func pick(_ suggestion: Suggestion) {
        model.use(suggestion: suggestion.prompt)
        ComposerFocus.armCaret()
    }

    // MARK: Notices

    /// A transient notice (a turn already running, a saved file, a paste that
    /// found no image) as a quiet row in the column's own flow above the
    /// composer — it covers nothing and, unlike a floating toast layer, it
    /// never sits between the pointer and the controls.
    private func noticeRow(_ notice: String) -> some View {
        HStack(spacing: UILayout.pad8) {
            Glyph(model: model, icon: .info, points: 13, role: .muted)
            Text(notice)
                .textStyle(Typography.caption, model.surface.text)
                .lineLimit(2)
            Spacer(minLength: UILayout.pad4)
        }
        .padding(.horizontal, UILayout.pad12)
        .padding(.vertical, UILayout.pad8)
        .background(
            PanelFill(fill: model.surface.raised, ring: model.surface.edgeChip, radius: UILayout.controlRadius)
        )
        .padding(.horizontal, UILayout.pad12)
        .padding(.bottom, UILayout.pad8)
    }

    // MARK: Suggestions

    private var suggestions: some View {
        suggestionCards
            .padding(.horizontal, UILayout.pad12)
            .padding(.bottom, UILayout.pad8)
    }

    // MARK: Composer

    private var providerLabel: String {
        let llm = model.workspace.settings.llm
        return llm.provider == UIText.providerACPValue ? llm.acpAgentId : llm.textModel
    }
    private var composer: some View {
        VStack(alignment: .leading, spacing: UILayout.pad4) {
            if !model.attachments.isEmpty { attachmentChips }
            LocalRegion(source: model.interaction.composerText) {
                ComposerEditor(model: model)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: UILayout.pad8) {
                IconButton(
                    model: model,
                    icon: .attach,
                    label: UIText.attach,
                    side: 28,
                    points: 16,
                    active: false,
                    raised: false,
                    action: { chooseFiles() }
                )
                Text(providerLabel)
                    .textStyle(Typography.caption, model.surface.muted)
                    .lineLimit(1)
                Spacer(minLength: 0)
                LocalRegion(source: model.interaction.composerText) {
                    SendButton(model: model)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, ComposerShape.inset)
        .frame(maxWidth: .infinity)
        .background(NavigatorField(model: model, radius: ComposerShape.radius))
        .fieldFocusRing()
        .padding(.horizontal, 11)
        .padding(.bottom, 11)
    }

    private var attachmentChips: some View {
        HStack(spacing: UILayout.pad6) {
            ForEach(model.attachments) { attachment in
                HStack(spacing: UILayout.pad6) {
                    if attachment.kind == .photo {
                        PhotoTile(
                            model: model, thumbURL: attachment.thumbURL,
                            points: AttachmentThumbnails.chipPoints)
                    } else {
                        Glyph(model: model, icon: .cube, points: 16, role: .onAccent)
                            .frame(
                                width: AttachmentThumbnails.chipPoints,
                                height: AttachmentThumbnails.chipPoints)
                    }
                    Text(attachment.chipLabel)
                        .textStyle(Typography.caption, model.surface.onAccent)
                        .lineLimit(1)
                    Button(action: { model.removeAttachment(attachment.id) }) {
                        Glyph(model: model, icon: .close, points: 11, role: .onAccent)
                    }
                    .buttonStyle(.plain)
                    .inkFocusRing()
                    .help(UIText.removeAttachment)
                }
                .padding(.leading, UILayout.pad6)
                .padding(.trailing, UILayout.pad8)
                // A photo chip is as tall as its tile plus a quiet margin; the
                // compact STL chip keeps the status pill's height.
                .frame(
                    minHeight: chipHeight(for: attachment), maxHeight: chipHeight(for: attachment)
                )
                .background(
                    RoundedRectangle(cornerRadius: ComposerShape.inner(standalone: Double(UILayout.controlRadius)))
                        .fill(model.surface.accentFill)
                )
            }
            Spacer(minLength: 0)
        }
    }

    /// The chip's height: a photo's tile plus 6 pt of air above and below it, so
    /// the thumbnail is what the chip is; an STL's stays a one-line pill.
    private func chipHeight(for attachment: Attachment) -> Double {
        guard attachment.kind == .photo else { return UILayout.statusPillHeight }
        return AttachmentThumbnails.chipPoints + Double(UILayout.pad6) * 2
    }
}

/// The composer ring is painted within the inset, not added to it.
private enum ComposerShape {
    static let radius = 14
    static let inset = 8

    static func inner(standalone: Double) -> Double {
        UILayout.innerRadius(outer: Double(radius), padding: Double(inset), standalone: standalone)
    }
}

/// Keep setup available after a refused send without treating it as a build error.
private struct APIKeyAction: View {
    let model: AppModel
    @State private var hovering = false

    var body: some View {
        Button(action: { model.openOverlay(.settings) }) {
            HStack(spacing: 6) {
                Glyph(model: model, icon: .gear, points: 15, role: hovering ? .ink : .muted)
                Text("Set up API key")
                    .textStyle(Typography.bodySmall, hovering ? model.surface.text : model.surface.muted)
                Glyph(model: model, icon: .chevronRight, points: 11, role: hovering ? .ink : .muted)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32, alignment: .leading)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(UIText.openSettings)
        .padding(.horizontal, 11)
        .padding(.bottom, 4)
    }
}

/// Suggestion rows reuse the navigator's translucent surface.
struct SuggestionCard: View {
    let model: AppModel
    let title: String
    /// The prompt the card fills into the composer: the tooltip says the whole
    /// of it, since the card itself carries only the terse label.
    let hint: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Glyph(model: model, icon: .sparkle, points: 15, role: .clay)
                Text(title)
                    .textStyle(Typography.bodySmall, model.surface.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Glyph(model: model, icon: .chevronRight, points: 12, role: .muted)
            }
            .padding(.horizontal, 10)
            .frame(
                maxWidth: .infinity, minHeight: UILayout.suggestionCardHeight,
                maxHeight: UILayout.suggestionCardHeight, alignment: .leading
            )
            .background(PanelFill(fill: model.workspaceGlass, ring: model.surface.edgeCard, radius: 10))
        }
        .buttonStyle(.plain)
        .help(hint)
    }
}

// MARK: - Send button

/// What the composer's right end shows: one control, two faces, the same
/// footprint (docs/ux.md §5.1). Idle shows **Send** — enabled or disabled, the
/// pill is always there; while a turn runs the same box is **Stop**. The
/// decision is pure so a missing branch is a test failure, never an empty
/// composer.
enum ComposerAction: Equatable {
    case send(enabled: Bool)
    case stop

    static func of(isRunning: Bool, canSend: Bool) -> ComposerAction {
        isRunning ? .stop : .send(enabled: canSend)
    }
}

/// The primary action of the composer. While a turn runs the same footprint
/// holds **Stop**: a real button (focusable, reachable with Tab) that cancels
/// the turn quietly — no banner, no `try again`, nothing saved, and the draft
/// comes back (docs/ux.md §5.1). The row never jumps between the two.
struct SendButton: View {
    let model: AppModel

    private var action: ComposerAction {
        ComposerAction.of(isRunning: model.isRunning, canSend: model.canSend)
    }

    var body: some View {
        let stopping = action == .stop
        let enabled = action != .send(enabled: false)
        Button(action: {
            if stopping { model.cancelRunning() } else if enabled { model.send() }
        }) {
            HStack(spacing: 6) {
                Text(stopping ? UIText.stop : UIText.send)
                    .textStyle(Typography.buttonSmall, model.surface.onAccent)
                    .lineLimit(1)
                Glyph(model: model, icon: stopping ? .close : .send, points: 15, role: .onAccent)
            }
            .frame(width: 76, height: 28)
            .background(
                RoundedRectangle(cornerRadius: ComposerShape.inner(standalone: 14))
                    .fill(model.surface.accentFill)
            )
        }
        .buttonStyle(.plain)
        .inkFillFocusRing()
        .disabled(!enabled)
        .help(stopping ? UIText.stop : UIText.send)
    }
}

// MARK: - Transcript rows

public enum TranscriptItem: Identifiable, Equatable, Sendable {
    case message(ChatMessage)
    case pending(PendingBubble)
    case running

    public var id: String {
        switch self {
        case .message(let message): return message.id
        case .pending: return "pending-bubble"
        case .running: return "running-card"
        }
    }
}

struct TranscriptRow: View {
    let model: AppModel
    let item: TranscriptItem

    var body: some View {
        switch item {
        case .message(let message):
            if message.role == .user {
                UserBubble(model: model, message: message)
            } else {
                AssistantCard(model: model, message: message)
            }
        case .pending(let bubble):
            PendingBubbleView(model: model, bubble: bubble)
        case .running:
            RunningCard(model: model)
        }
    }
}

/// A user's message: right-aligned, warm tint, with its attachment chips.
struct UserBubble: View {
    let model: AppModel
    let message: ChatMessage

    var body: some View {
        Group {
            VStack(alignment: .leading, spacing: UILayout.pad6) {
                PromptText(text: message.content, model: model)
                let photos = Display.photoThumbs(message.meta)
                if !photos.isEmpty {
                    // The reference photo itself, not a count: the same thumbnail
                    // the composer chip showed, kept beside the message by the core.
                    HStack(spacing: UILayout.pad6) {
                        ForEach(photos, id: \.self) { thumb in
                            PhotoTile(model: model, thumbURL: thumb)
                        }
                    }
                }
                let badges = Display.photoBadges(message.meta)
                if photos.isEmpty, !badges.isEmpty {
                    HStack(spacing: UILayout.pad8) {
                        ForEach(badges, id: \.self) { badge in
                            Text(badge)
                                .textStyle(Typography.caption, model.surface.muted)
                                .lineLimit(1)
                        }
                    }
                }
                if let stl = Display.stlBadge(message.meta) {
                    Text(stl)
                        .font(.token(Typography.monoStats).tabularDigits())
                        .foregroundColor(model.surface.muted)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .background(PanelFill(fill: model.surface.accentSoft, radius: 11))
        }
        .padding(.leading, 17)
        .frame(maxWidth: .infinity, alignment: .topTrailing)
    }
}

struct PendingBubbleView: View {
    let model: AppModel
    let bubble: PendingBubble

    var body: some View {
        Group {
            VStack(alignment: .leading, spacing: UILayout.pad6) {
                PromptText(text: bubble.text, model: model)
                if !bubble.thumbs.isEmpty {
                    HStack(spacing: UILayout.pad6) {
                        ForEach(bubble.thumbs, id: \.self) { thumb in
                            PhotoTile(model: model, thumbURL: thumb)
                        }
                    }
                }
                if !bubble.chips.isEmpty {
                    HStack(spacing: UILayout.pad8) {
                        ForEach(bubble.chips, id: \.self) { chip in
                            Text(chip)
                                .textStyle(Typography.caption, model.surface.muted)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .background(PanelFill(fill: model.surface.accentSoft, radius: 11))
            .opacity(0.66)
        }
        .padding(.leading, 17)
        .frame(maxWidth: .infinity, alignment: .topTrailing)
    }
}

/// The assistant's card: prose, code cards, then the quiet meta rows.
struct AssistantCard: View {
    let model: AppModel
    let message: ChatMessage

    private var segments: [MarkdownSegment] { MessageMarkup.segments(message.content) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Glyph(model: model, icon: .sparkle, points: 15, role: .clay)
                Text(UIText.appName).textStyle(Typography.label, model.surface.text)
                Spacer(minLength: 0)
                if let ms = message.meta["exec_ms"]?.intValue, ms > 0 {
                    Text("\(ms) ms build").textStyle(Typography.caption, model.surface.muted)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 20)
            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                switch segment {
                case .text(let text):
                    ProseBlocks(model: model, blocks: MessageMarkup.blocks(text))
                case .code(let language, let body):
                    CodeCard(
                        model: model,
                        cardID: "\(message.id)-code-\(index)",
                        language: language,
                        text: body
                    )
                }
            }
            metaRows
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var metaRows: some View {
        if Display.didRepair(message.meta) {
            Text(UIText.repairedNote)
                .textStyle(Typography.caption, model.surface.muted)
        }
        if Display.codeMissing(message.meta) {
            ActionButton(
                surface: model.surface,
                title: UIText.retryLower,
                kind: .raised,
                size: .small,
                enabled: !model.isRunning,
                action: { model.retry() }
            )
        }
        if let detail = Display.errorDetail(message.meta) {
            DisclosureRow(
                model: model,
                id: "detail-\(message.id)",
                title: UIText.errorDetail,
                tone: model.surface.danger,
                text: detail,
                mono: true
            )
        }
        if let code = message.code, !code.isEmpty, !segments.contains(where: { segment in
            if case .code(_, let body) = segment {
                return body.trimmingCharacters(in: .whitespacesAndNewlines) == code.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return false
        }) {
            CodeCard(model: model, cardID: "script-\(message.id)", language: "pgs", text: code)
        }
    }
}

/// Paragraphs and list items of one prose segment.
struct ProseBlocks: View {
    let model: AppModel
    let blocks: [MarkdownBlock]

    var body: some View {
        VStack(alignment: .leading, spacing: UILayout.pad8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .paragraph(let tokens):
                    Text(MessageMarkup.plain(tokens))
                        .textStyle(Typography.bodySmall, model.surface.text)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                case .bullet(let tokens):
                    HStack(alignment: .top, spacing: UILayout.pad8) {
                        PanelFill(fill: model.surface.borderStrong, radius: 2)
                            .frame(width: UILayout.pad4, height: UILayout.pad4)
                            .padding(.top, UILayout.pad8)
                        Text(MessageMarkup.plain(tokens))
                            .textStyle(Typography.bodySmall, model.surface.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                case .numbered(let number, let tokens):
                    HStack(alignment: .top, spacing: UILayout.pad8) {
                        Text(number)
                            .font(.token(Typography.monoStats).tabularDigits())
                            .foregroundColor(model.surface.muted)
                            .frame(width: UILayout.pad20, alignment: .leading)
                        Text(MessageMarkup.plain(tokens))
                            .textStyle(Typography.bodySmall, model.surface.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }
}

/// A disclosure: one quiet toggle row that opens into a mono block.
struct DisclosureRow: View {
    let model: AppModel
    let id: String
    let title: String
    var tone: Color
    let text: String
    var mono: Bool = true

    private var isOpen: Bool { model.interaction.chatDisclosures.wrappedValue.open.contains(id) }

    var body: some View {
        LocalRegion(source: model.interaction.chatDisclosures) {
            VStack(alignment: .leading, spacing: UILayout.pad8) {
                Button(action: { model.toggleDisclosure(id) }) {
                    HStack(spacing: UILayout.pad6) {
                        Glyph(model: model, icon: isOpen ? .chevronDown : .chevronRight, points: 13, role: .muted)
                        Text(title)
                            .textStyle(Typography.caption, tone)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .disclosureTrigger(model)
                .help(title)

                if isOpen {
                    Text(
                        Display.wrapCode(
                            Display.capLines(text, limit: UILayout.disclosureLineLimit),
                            columns: UILayout.codeColumns(for: model.windowWidth))
                    )
                    .font(.token(Typography.monoCode))
                    .foregroundColor(model.surface.text)
                    .multilineTextAlignment(.leading)
                    .padding(UILayout.pad12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            PanelFill(fill: model.surface.raised, ring: model.surface.edgeCard, radius: UILayout.controlRadius)
                        )
                }
            }
            .disclosureMotion(model, isOpen: isOpen)
        }
    }
}

/// Compact code disclosure. Copy remains available without expanding the code.
struct CodeCard: View {
    let model: AppModel
    let cardID: String
    let language: String?
    let text: String

    private var isCollapsed: Bool { !model.interaction.chatDisclosures.wrappedValue.open.contains(cardID) }
    private var showsAll: Bool { model.expandedCards.contains(cardID) }
    private var lineCount: Int { MessageMarkup.lineCount(text) }
    private var visibleLines: Int { showsAll ? lineCount : min(lineCount, UILayout.codeLineLimit) }
    private var visibleText: String {
        let lines = text.components(separatedBy: "\n").prefix(visibleLines)
        return Display.wrapCode(
            lines.joined(separator: "\n"), columns: UILayout.codeColumns(for: model.windowWidth))
    }
    private var hiddenLines: Int { max(0, lineCount - visibleLines) }

    var body: some View {
        LocalRegion(source: model.interaction.chatDisclosures) {
            VStack(alignment: .leading, spacing: 0) {
                header
                if !isCollapsed { expandedCard }
            }
            .background(PanelFill(fill: model.workspaceGlass, ring: model.surface.edgeCard, radius: 8))
            .disclosureMotion(model, isOpen: !isCollapsed, expanded: showsAll)
        }
    }

    private var expandedCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            rule
            Text(visibleText)
                .font(.token(Typography.monoCode))
                .foregroundColor(model.surface.text)
                .multilineTextAlignment(.leading)
                .padding(UILayout.pad12)
                .frame(maxWidth: .infinity, alignment: .leading)
            if hiddenLines > 0 {
                rule
                footer
            }
        }
    }

    private var rule: some View {
        PanelFill(fill: model.surface.hairline, radius: 0)
            .frame(maxWidth: .infinity, minHeight: Metrics.borderWidth, maxHeight: Metrics.borderWidth)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text(language?.uppercased() ?? UIText.bareCodeLanguage)
                .textStyle(Typography.buttonSmall, model.surface.text)
                .lineLimit(1)
            Text(UIText.lines(lineCount))
                .textStyle(Typography.caption, model.surface.muted)
                .lineLimit(1)
            Spacer(minLength: 0)
            Button(action: { model.copy(text: text, id: cardID) }) {
                HStack(spacing: 4) {
                    Glyph(model: model, icon: model.copiedID == cardID ? .check : .copy, points: 14)
                    Text(model.copiedID == cardID ? UIText.copied : UIText.copy)
                        .textStyle(Typography.caption, model.surface.text)
                        .lineLimit(1)
                }
                .frame(minHeight: 28)
            }
            .buttonStyle(.plain)
            cardAction(isCollapsed ? UIText.show : UIText.hide) { model.toggleDisclosure(cardID) }
        }
        .padding(.leading, 11)
        .padding(.trailing, 4)
        .frame(maxWidth: .infinity, minHeight: 35, maxHeight: 35)
    }

    private var footer: some View {
        HStack(spacing: UILayout.pad8) {
            Text(UIText.moreLines(hiddenLines))
                .textStyle(Typography.caption, model.surface.muted)
                .lineLimit(1)
            Spacer(minLength: UILayout.pad4)
            cardAction(UIText.showAll) {
                TranscriptScroll.holdReadingPosition()
                model.expandCard(cardID)
            }
        }
        .padding(.horizontal, UILayout.pad12)
        .frame(maxWidth: .infinity, minHeight: UILayout.codeHeaderHeight, maxHeight: UILayout.codeHeaderHeight)
    }

    private func cardAction(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .textStyle(Typography.caption, model.surface.text)
                .lineLimit(1)
                .padding(.horizontal, Int(Metrics.controlPaddingHorizontalSmall))
                .frame(minHeight: Metrics.buttonHeightSmall, maxHeight: Metrics.buttonHeightSmall)
        }
        .buttonStyle(.plain)
        .disclosureTrigger(model)
    }
}


/// The assistant slot while a turn runs: animated dots, the stage word and the
/// elapsed seconds.
struct RunningCard: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: UILayout.pad8) {
                LocalRegion(source: model.interaction.dotPhase) {
                    HStack(spacing: UILayout.pad4) {
                        ForEach(Array(model.dotOpacities.enumerated()), id: \.offset) { _, value in
                            PanelFill(fill: model.surface.borderStrong, radius: UILayout.pad4)
                                .frame(width: UILayout.pad6, height: UILayout.pad6)
                                .opacity(value)
                        }
                    }
                }
                Text(model.turn.stage ?? UIText.stageWorking)
                    .textStyle(Typography.bodySmall, model.surface.text)
                    .lineLimit(1)
                Text("·")
                    .textStyle(Typography.bodySmall, model.surface.muted)
                LocalRegion(source: model.interaction.elapsedSeconds) {
                    Text(Display.elapsed(model.elapsedSeconds))
                        .font(.token(Typography.monoStats).tabularDigits())
                        .foregroundColor(model.surface.muted)
                        .frame(minWidth: UILayout.elapsedWidth, alignment: .leading)
                }
                Spacer(minLength: UILayout.pad8)
                ActionButton(
                    surface: model.surface,
                    title: UIText.stop,
                    kind: .ghost,
                    size: .small,
                    action: { model.cancelRunning() }
                )
            }
            .padding(.horizontal, UILayout.pad16)
            .frame(maxWidth: .infinity, minHeight: UILayout.runningCardHeight, maxHeight: UILayout.runningCardHeight, alignment: .leading)
            .background(
                PanelFill(fill: model.surface.raised, ring: model.surface.edgeCard, radius: UILayout.panelRadius)
            )
            Spacer(minLength: UILayout.pad16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Error banner

struct BannerView: View {
    let model: AppModel
    let banner: ChatBanner

    var body: some View {
        VStack(alignment: .leading, spacing: UILayout.pad8) {
            HStack(spacing: UILayout.pad8) {
                Glyph(model: model, icon: .alert, points: 16, role: .danger)
                Text(banner.message)
                    .textStyle(Typography.bodySmall, model.surface.danger)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if banner.retry {
                    ActionButton(
                        surface: model.surface,
                        title: UIText.retry,
                        kind: .raised,
                        size: .small,
                        enabled: !model.isRunning,
                        action: { model.retry() }
                    )
                }
                if banner.openSettings {
                    ActionButton(
                        surface: model.surface,
                        title: UIText.openSettings,
                        kind: .raised,
                        size: .small,
                        action: { model.openOverlay(.settings) }
                    )
                }
            }
            if let detail = banner.detail, !detail.isEmpty {
                DisclosureRow(
                    model: model,
                    id: "banner-detail",
                    title: UIText.errorDetail,
                    tone: model.surface.danger,
                    text: detail,
                    mono: true
                )
            }
        }
        .padding(UILayout.pad12)
        .background(
            PanelFill(fill: model.surface.errorCard, ring: model.surface.dangerRing, radius: UILayout.panelRadius)
        )
        .padding(.horizontal, UILayout.pad12)
        .padding(.bottom, UILayout.pad8)
    }
}
