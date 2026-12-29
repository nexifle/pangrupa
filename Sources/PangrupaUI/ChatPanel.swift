// Pangrupa — the conversation panel: header, transcript, banners and composer.
//
// The transcript is one column of turns with generous breathing room: the user's
// words on the right in a tinted bubble, the assistant's on the left in a raised
// card whose fenced code became its own card. Nothing is a wall of text: every
// long value sits behind a toggle row.

import PangrupaCore
import PangrupaDesign
import SwiftCrossUI

struct ChatPanel: View {
    @Bindable var model: AppModel
    /// The toolkit's open-file action: the fallback the picker takes where the
    /// platform dialog is not ours to build (see `ImagePicker`).
    @Environment(\.chooseFile) var chooseFile

    var body: some View {
        VStack(spacing: 0) {
            header
            transcript
            if model.noKeyNotice { noKeyBanner }
            if let banner = model.banner { BannerView(model: model, banner: banner) }
            // The suggestion cards are the empty transcript's whole content, so
            // they only come back above the composer when a transcript exists
            // without a user turn yet.
            if model.showsSuggestions, !model.transcriptItems.isEmpty { suggestions }
            if let notice = model.notice { noticeRow(notice) }
            composer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            PanelFill(fill: model.surface.surface, ring: model.surface.edgeCard, radius: UILayout.panelRadius)
        )
        // Ctrl+V and a dropped file attach a photo, and Escape closes what is
        // open: one install on the native window covers all three (Linux; a
        // no-op elsewhere). `modal` is true while a sheet is over the shell:
        // the sheet then holds the keyboard and the composer behind the scrim
        // takes none of it (`SheetFocus`).
        .attachGestures(
            paste: { model.pasteClipboardImage() },
            drop: { url in model.attach(url: url) },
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
                // Then the two panels that are drawers only at a narrow width.
                if model.drawerOpen {
                    model.drawerOpen = false
                    return true
                }
                if model.inspectorOpen, !model.showsInspectorColumn {
                    model.inspectorOpen = false
                    return true
                }
                return false
            },
            modal: SheetFocusState.isModal(model.overlay)
        )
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
        // On the field, washed rather than banded: the ink is carried by the
        // title itself (docs/design.md §1 — no pale mid-tone slab).
        VStack(spacing: 0) {
            HStack(spacing: UILayout.pad8) {
                VStack(alignment: .leading, spacing: UILayout.pad4) {
                    Text(model.currentTitle)
                        .textStyle(Typography.sectionTitle, model.surface.text)
                        .lineLimit(1)
                    // Plain muted caption, not a chip: a ringed box inside a
                    // filled card of the same tone is a box in a box.
                    Text(subtitle)
                        .textStyle(Typography.caption, model.surface.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: UILayout.pad8)
                if model.isRunning {
                    StatPill(
                        model: model,
                        icon: nil,
                        text: model.turn.stage ?? UIText.stageWorking,
                        dot: model.surface.borderStrong
                    )
                }
            }
            .padding(.horizontal, UILayout.pad12)
            .padding(.vertical, UILayout.pad8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // The current part's header is the accent wash (clay over sand, one
        // layer deep): it names what this transcript is about, and it is the
        // chat column's one accent object (docs/design.md §8.3).
        .background(Wash(surface: model.surface, radius: UILayout.controlRadius))
        .padding(.horizontal, UILayout.pad12)
        .padding(.top, UILayout.pad12)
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
                    .padding(UILayout.pad16)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.bottom, UILayout.pad20)
                    .opacity(model.fade)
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

    /// The empty transcript is the chat column's one quiet invitation: a small    /// caps heading and three suggestion cards. It never repeats the studio's
    /// "No model yet." — the viewer owns the primary invitation, this is the
    /// secondary one (docs/ux.md §6).
    private var emptyTranscript: some View {
        VStack(alignment: .leading, spacing: UILayout.pad12) {
            Text(UIText.suggestionCaps)
                .sectionLabel(model.surface)
                .lineLimit(1)
            suggestionCards
            Text(UIText.transcriptEmptyCaption)
                .textStyle(Typography.caption, model.surface.muted)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(UILayout.pad16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(model.fade)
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

    private var noKeyBanner: some View {
        HStack(spacing: UILayout.pad8) {
            Glyph(model: model, icon: .alert, points: 15, role: .muted)
            Text(UIText.noKeyBanner)
                .textStyle(Typography.bodySmall, model.surface.muted)
                .lineLimit(1)
            Spacer(minLength: UILayout.pad4)
            ActionButton(
                surface: model.surface,
                title: UIText.openSettings,
                kind: .ghost,
                size: .small,
                action: { model.openOverlay(.settings) }
            )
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

    private var composer: some View {
        VStack(alignment: .leading, spacing: UILayout.pad8) {
            if !model.attachments.isEmpty { attachmentChips }
            HStack(spacing: UILayout.pad8) {
                // A bare glyph on the tray: the card is the one surface, so the
                // attach affordance is an icon, not a second box. It opens the
                // operating system's own file chooser — a photo is picked, never
                // typed.
                IconButton(
                    model: model,
                    icon: .attach,
                    label: UIText.attach,
                    side: UILayout.composerFieldHeight,
                    active: false,
                    raised: false,
                    action: { chooseFiles() }
                )
                LocalRegion(source: model.interaction.composerText) {
                    HStack(spacing: UILayout.pad8) {
                        // The entry stays live while a turn runs: a disabled GTK entry
                        // drops keyboard focus the moment a send starts, and the next
                        // message is often typed while the model is still thinking. A
                        // Return during a turn lands on `send()`'s busy refusal, which
                        // keeps the draft.
                        TextField(UIText.composerPlaceholder, text: $model.composerText)
                            // A file dropped on the text box attaches too: without this the
                            // toolkit's own entry drop types the file's path into it.
                            // (`fileDropTarget` is declared on `TextField`, so it has to sit
                            // on the field itself, before any modifier erases the type.)
                            .fileDropTarget()
                            // The first keystroke of a launch is a prompt, not a theme
                            // flip: the entry asks for focus once it is on screen.
                            .focusedAtCreation()
                            .font(.token(Typography.body))
                            .foregroundColor(model.surface.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            // A single-line field cannot show a 44-character prompt whole:
                            // the tail is on screen (the caret is at the end), the rest is
                            // one hover away.
                            .help(model.composerText)
                            .onSubmit { model.send() }
                        SendButton(model: model)
                    }
                }
            }
        }        .padding(UILayout.pad12)
        .frame(maxWidth: .infinity)
        // The input tray is a raised field container (docs/design.md §5: the
        // container is the field; the entry paints nothing). Opaque, so the
        // scroll content ends at its edge.
        .background(
            PanelFill(fill: model.surface.tray, ring: model.surface.edgeTray, radius: UILayout.controlRadius)
        )
        // The tray is the composer field: the skin lights the token focus ring on
        // it while the entry inside holds the keyboard (`FieldSkin`), and the
        // entry paints no ring of its own.
        .fieldFocusRing()
        .padding(.horizontal, UILayout.pad12)
        .padding(.bottom, UILayout.pad12)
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
                // The ink chip on the raised composer tray: the same ink mass the
                // user's bubble and the primary CTA carry, so an attachment reads
                // as part of what will be sent.
                .background(
                    PanelFill(
                        fill: model.surface.accentFill, ring: nil,
                        radius: UILayout.controlRadius)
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

/// One suggestion: a card on the field — the clay marker tile, the terse
/// label and a quiet chevron. Washed (`accentSoft` over `raised`), so the
/// three cards are the chat column's one accent object and the empty frame
/// carries its clay share (docs/design.md §8.3).
struct SuggestionCard: View {
    let model: AppModel
    let title: String
    /// The prompt the card fills into the composer: the tooltip says the whole
    /// of it, since the card itself carries only the terse label.
    let hint: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: UILayout.pad12) {
                PanelFill(fill: model.surface.accent, radius: UILayout.tileRadius)
                    .overlay { Glyph(model: model, icon: .sparkle, points: 13, role: .onClay) }
                    .frame(width: UILayout.suggestionTile, height: UILayout.suggestionTile)
                Text(title)
                    .textStyle(Typography.bodySmall, model.surface.text)
                    .lineLimit(1)
                Spacer(minLength: UILayout.pad8)
                Glyph(model: model, icon: .chevronRight, points: 12, role: .muted)
            }
            .padding(.horizontal, UILayout.pad12)
            .frame(
                maxWidth: .infinity, minHeight: UILayout.suggestionCardHeight,
                maxHeight: UILayout.suggestionCardHeight, alignment: .leading
            )
            .background(Wash(surface: model.surface, radius: UILayout.controlRadius))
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
        switch action {
            case .stop:
                stopButton
            case .send(let enabled):
                sendButton(enabled: enabled)
        }
    }

    private var stopButton: some View {
        Button(action: { model.cancelRunning() }) {
            HStack(spacing: UILayout.pad6) {
                Glyph(model: model, icon: .close, points: 12, role: .onAccent)
                Text(UIText.stop)
                    .textStyle(Typography.button, model.surface.onAccent)
                    .lineLimit(1)
            }
            .padding(.horizontal, Int(Metrics.controlPaddingHorizontalMedium))
            .frame(minHeight: UILayout.composerFieldHeight, maxHeight: UILayout.composerFieldHeight)
            .background(
                PanelFill(fill: model.surface.accentFill, ring: nil, radius: UILayout.controlRadius))
        }
        .buttonStyle(.plain)
        // An ink pill on the light tray: the inner frame takes the pill's own
        // ink (`inkFill` = `onAccent`, -5px).
        .inkFillFocusRing()
        .help(UIText.stop)
    }

    private func sendButton(enabled: Bool) -> some View {
        ActionButton(
            surface: model.surface,
            title: UIText.send,
            kind: .primary,
            enabled: enabled,
            action: { model.send() }
        )
        .frame(height: UILayout.composerFieldHeight)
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
        HStack(spacing: 0) {
            Spacer(minLength: UILayout.pad24)
            VStack(alignment: .leading, spacing: UILayout.pad6) {
                Text(message.content)
                    .textStyle(Typography.body, model.surface.onAccent)
                    .multilineTextAlignment(.leading)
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
                                .textStyle(Typography.caption, model.surface.onAccent.opacity(0.78))
                                .lineLimit(1)
                        }
                    }
                }
                if let stl = Display.stlBadge(message.meta) {
                    // A quiet line on the ink, not a box inside a box.
                    Text(stl)
                        .font(.token(Typography.monoStats).tabularDigits())
                        .foregroundColor(model.surface.onAccent.opacity(0.78))
                        .lineLimit(1)
                }
            }
            .padding(UILayout.pad12)
            // The user's voice is the transcript's ink mass: espresso with the
            // sand label in the light theme (8.71:1), linen with the espresso
            // label in the dark one — the same fill as the primary CTA.
            .background(
                PanelFill(fill: model.surface.accentFill, ring: nil, radius: UILayout.panelRadius)
            )
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

struct PendingBubbleView: View {
    let model: AppModel
    let bubble: PendingBubble

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: UILayout.pad24)
            VStack(alignment: .leading, spacing: UILayout.pad6) {
                Text(bubble.text)
                    .textStyle(Typography.body, model.surface.onAccent)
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
                                .textStyle(Typography.caption, model.surface.onAccent.opacity(0.78))
                                .lineLimit(1)
                        }
                    }
                }
            }
            .padding(UILayout.pad12)
            .background(
                PanelFill(fill: model.surface.accentFill, ring: nil, radius: UILayout.panelRadius)
            )
            .opacity(0.66)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// The assistant's card: prose, code cards, then the quiet meta rows.
struct AssistantCard: View {
    let model: AppModel
    let message: ChatMessage

    private var segments: [MarkdownSegment] { MessageMarkup.segments(message.content) }

    var body: some View {
        // One raised card per answer: the prose on `raised`, the script as the ink
        // editor card, the quiet meta rows under them. The bubbles (both voices)
        // are raised; linen is spent on the inspector's tables and the composer
        // tray, never on a message.
        VStack(alignment: .leading, spacing: UILayout.pad12) {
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
        .padding(UILayout.pad16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            PanelFill(fill: model.surface.raised, ring: model.surface.edgeCard, radius: UILayout.panelRadius)
        )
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
        if let code = message.code, !code.isEmpty {
            DisclosureRow(
                model: model,
                id: "script-\(message.id)",
                title: UIText.scriptDisclosure,
                tone: model.surface.muted,
                text: code,
                mono: true
            )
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
                        .textStyle(Typography.body, model.surface.text)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                case .bullet(let tokens):
                    HStack(alignment: .top, spacing: UILayout.pad8) {
                        PanelFill(fill: model.surface.borderStrong, radius: 2)
                            .frame(width: UILayout.pad4, height: UILayout.pad4)
                            .padding(.top, UILayout.pad8)
                        Text(MessageMarkup.plain(tokens))
                            .textStyle(Typography.body, model.surface.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                case .numbered(let number, let tokens):
                    HStack(alignment: .top, spacing: UILayout.pad8) {
                        Text(number)
                            .font(.token(Typography.monoStats).tabularDigits())
                            .foregroundColor(model.surface.muted)
                            .frame(width: UILayout.pad20, alignment: .leading)
                        Text(MessageMarkup.plain(tokens))
                            .textStyle(Typography.body, model.surface.text)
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

    private var isOpen: Bool { model.openDisclosures.contains(id) }

    var body: some View {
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
    }
}

/// A fenced code block: the script as an embedded editor card. In the light
/// theme it is ink — the accent fill (espresso) with inverted sand mono text, a
/// hairline header strip and Copy / Collapse in the inverted ink; in the dark
/// theme a light card would glare, so it stays `raised` with the theme's own
/// ink. No syntax colours: they cannot carry contrast on espresso. It carries
/// at most `UILayout.codeLineLimit` lines in the flow.
struct CodeCard: View {
    let model: AppModel
    let cardID: String
    let language: String?
    let text: String

    private var isCollapsed: Bool { model.collapsedCards.contains(cardID) }
    private var showsAll: Bool { model.expandedCards.contains(cardID) }
    private var lineCount: Int { MessageMarkup.lineCount(text) }
    private var visibleLines: Int { showsAll ? lineCount : min(lineCount, UILayout.codeLineLimit) }
    private var visibleText: String {
        let lines = text.components(separatedBy: "\n").prefix(visibleLines)
        return Display.wrapCode(
            lines.joined(separator: "\n"), columns: UILayout.codeColumns(for: model.windowWidth))
    }
    private var hiddenLines: Int { max(0, lineCount - visibleLines) }
    /// The ink card, both themes (docs/design.md §5): `accentFill` is espresso in
    /// the light theme and linen in the dark one, and `onAccent` is the label on
    /// it either way — in dark the card is the light mass the theme is built on.
    private var cardFill: Color { model.surface.accentFill }
    private var cardRing: Color? { nil }
    /// The code and the header's actions.
    private var cardInk: Color { model.surface.onAccent }
    /// Everything second to the code: line counts, "more lines", collapsed chevron.
    private var secondaryInk: Color { model.surface.onAccent.opacity(0.72) }
    private var cardRadius: Int { UILayout.panelRadius }

    var body: some View {
        if isCollapsed {
            collapsedRow
        } else {
            expandedCard
        }
    }

    private var collapsedRow: some View {
        Button(action: { model.toggleCardCollapsed(cardID) }) {
            HStack(spacing: UILayout.pad8) {
                Glyph(model: model, icon: .chevronRight, points: 13, role: .onAccent)
                languageChip
                Text(UIText.lines(lineCount))
                    .textStyle(Typography.caption, secondaryInk)
                    .lineLimit(1)
                Spacer(minLength: UILayout.pad4)
                Text(UIText.show)
                    .textStyle(Typography.buttonSmall, cardInk)
                    .lineLimit(1)
            }
            .padding(.horizontal, UILayout.pad12)
            .frame(
                maxWidth: .infinity, minHeight: UILayout.codeHeaderHeight,
                maxHeight: UILayout.codeHeaderHeight, alignment: .leading
            )
            .background(
                PanelFill(fill: cardFill, ring: cardRing, radius: cardRadius)
            )
        }
        .buttonStyle(.plain)
        .inkFocusRing()
    }

    private var expandedCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            rule
            Text(visibleText)
                .font(.token(Typography.monoCode))
                .foregroundColor(cardInk)
                .multilineTextAlignment(.leading)
                .padding(UILayout.pad12)
                .frame(maxWidth: .infinity, alignment: .leading)
            if hiddenLines > 0 || showsAll {
                rule
                footer
            }
        }
        .background(
            PanelFill(fill: cardFill, ring: cardRing, radius: cardRadius)
        )
    }

    private var rule: some View {
        PanelFill(fill: model.surface.onAccent.opacity(0.16), radius: 0)
            .frame(maxWidth: .infinity, minHeight: Metrics.borderWidth, maxHeight: Metrics.borderWidth)
    }

    /// The language label: plain inverted mono, 72 % — not a chip, which would
    /// be a light pill inside the ink card.
    private var languageChip: some View {
        Text(language ?? UIText.bareCodeLanguage)
            .font(.token(Typography.monoStats))
            .foregroundColor(secondaryInk)
            .lineLimit(1)
    }

    private var header: some View {
        HStack(spacing: UILayout.pad6) {
            languageChip
            Spacer(minLength: UILayout.pad4)
            cardAction(model.copiedID == cardID ? UIText.copied : UIText.copy) {
                model.copy(text: text, id: cardID)
            }
            cardAction(UIText.hide) { model.toggleCardCollapsed(cardID) }
        }
        .padding(.horizontal, UILayout.pad8)
        .frame(maxWidth: .infinity, minHeight: UILayout.codeHeaderHeight, maxHeight: UILayout.codeHeaderHeight)
    }

    private var footer: some View {
        HStack(spacing: UILayout.pad8) {
            if hiddenLines > 0 {
                Text(UIText.moreLines(hiddenLines))
                    .textStyle(Typography.caption, secondaryInk)
                    .lineLimit(1)
            }
            Spacer(minLength: UILayout.pad4)
            if hiddenLines > 0 {
                cardAction(UIText.showAll) { model.expandCard(cardID) }
            }
        }
        .padding(.horizontal, UILayout.pad12)
        .frame(maxWidth: .infinity, minHeight: UILayout.codeHeaderHeight, maxHeight: UILayout.codeHeaderHeight)
    }

    /// A quiet action on the card's own inverted ink (a ghost button's muted ink
    /// is invisible on the accent fill).
    private func cardAction(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.token(Typography.buttonSmall))
                .foregroundColor(cardInk)
                .lineLimit(1)
                .padding(.horizontal, Int(Metrics.controlPaddingHorizontalSmall))
                .frame(minHeight: Metrics.buttonHeightSmall, maxHeight: Metrics.buttonHeightSmall)
        }
        .buttonStyle(.plain)
        .inkFocusRing()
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
