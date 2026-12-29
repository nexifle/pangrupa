import PangrupaDesign
import SwiftCrossUI

#if canImport(Gtk)
import CGtk
import Gtk
import GtkBackend
#endif

#if canImport(Gtk)
/// A plain label has no ellipsizing layout or line limit. Measure and paint
/// with the same word/character wrapping, including after hard line breaks.
struct PromptText: GtkWidgetRepresentable {
    let text: String
    let model: AppModel

    func makeGtkWidget(context: Context) -> Gtk.Label {
        let label = Gtk.Label(string: "")
        label.wrap = true
        label.lineWrapMode = .wordCharacter
        label.maxWidthChars = 1
        label.xalign = 0
        label.yalign = 0
        gtk_widget_add_css_class(label.widgetPointer, "pangrupa-prompt")
        return label
    }

    func updateGtkWidget(_ label: Gtk.Label, context: Context) {
        if label.label != text { label.label = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, gtkWidget: Gtk.Label, context: Context) -> ViewSize {
        let width = proposal.width ?? .infinity
        guard width > 1 else { return ViewSize(width, 0) }
        let fontKey = FastPangoCache.FontKey(
            sizeBits: Typography.bodySmall.size.bitPattern,
            weight: PangoWeight(rawValue: 400),
            isMono: false
        )
        let size = FastPangoCache.measure(
            text: text,
            fontKey: fontKey,
            lineLimit: nil,
            proposedWidth: width.isFinite ? max(1, Int(width.rounded())) : nil,
            proposedHeight: nil,
            widget: gtkWidget.widgetPointer
        )
        return ViewSize(min(width, Double(size.x)), Double(size.y))
    }
}
#else
struct PromptText: View {
    let text: String
    let model: AppModel

    var body: some View {
        Text(text).textStyle(Typography.bodySmall, model.surface.text)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}
#endif

struct ComposerEditor: View {
    @Bindable var model: AppModel

    var body: some View {
        ZStack(alignment: .leading) {
            if model.composerText.isEmpty {
                FastText(UIText.composerPlaceholder, style: Typography.bodySmall, color: model.surface.muted, lineLimit: 1)
            }
            #if canImport(Gtk)
            DraftEditor(model: model)
            #else
            ScrollView {
                TextEditor(text: $model.composerText)
                    .font(.token(Typography.bodySmall))
                    .foregroundColor(model.surface.text)
            }
            .frame(minHeight: UILayout.composerFieldHeight, maxHeight: UILayout.composerMaxHeight)
            #endif
        }
    }
}

#if canImport(Gtk)
/// Keep the same GTK buffer across layout passes so typing, selection and
/// clipboard edits do not reset the insertion point or the scroll position.
private struct DraftEditor: GtkWidgetRepresentable {
    let model: AppModel

    func makeCoordinator() -> Gtk.TextView { Gtk.TextView() }

    func makeGtkWidget(context: Context) -> Gtk.ScrolledWindow {
        let editor = context.coordinator
        editor.wrapMode = .wordCharacter
        editor.acceptsTab = false
        editor.topMargin = 8
        editor.bottomMargin = 8
        editor.rightMargin = 8
        gtk_widget_add_css_class(editor.widgetPointer, "pangrupa-composer")
        let scroll = Gtk.ScrolledWindow()
        scroll.setScrollBarPresence(hasVerticalScrollBar: true, hasHorizontalScrollBar: false)
        scroll.setChild(editor)
        editor.buffer.changed = { [weak model] buffer in
            model?.composerText = buffer.text
        }
        let keys = EventControllerKey()
        keys.propagationPhase = .capture
        g_signal_connect_data(
            UnsafeMutableRawPointer(keys.gobjectPointer), "key-pressed",
            unsafeBitCast(draftKey, to: GCallback.self),
            Unmanaged.passRetained(model).toOpaque(), { data, _ in
                if let data { Unmanaged<AppModel>.fromOpaque(data).release() }
            }, GConnectFlags(rawValue: 0))
        gtk_widget_add_controller(editor.widgetPointer, OpaquePointer(keys.gobjectPointer))
        installEntryFileDrop(editor)
        ComposerFocus.grab(editor)
        return scroll
    }

    func updateGtkWidget(_ scroll: Gtk.ScrolledWindow, context: Context) {
        let buffer = context.coordinator.buffer
        let draft = model.composerText
        if buffer.text != draft {
            buffer.withBlockedSignal(named: "changed") { buffer.text = draft }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, gtkWidget: Gtk.ScrolledWindow, context: Context) -> ViewSize {
        let width = proposal.width ?? 200
        let minimum = UILayout.composerFieldHeight
        guard width.isFinite, width > 1 else { return ViewSize(width, minimum) }
        let editor = context.coordinator
        let fontKey = FastPangoCache.FontKey(
            sizeBits: Typography.bodySmall.size.bitPattern,
            weight: PangoWeight(rawValue: 400),
            isMono: false
        )
        let proposed = max(1, Int((width - Double(editor.rightMargin)).rounded()))
        let size = FastPangoCache.measure(
            text: model.composerText,
            fontKey: fontKey,
            lineLimit: nil,
            proposedWidth: proposed,
            proposedHeight: nil,
            widget: editor.widgetPointer
        )
        let height = Double(size.y + editor.topMargin + editor.bottomMargin)
        return ViewSize(width, min(UILayout.composerMaxHeight, max(minimum, height)))
    }
}

private let draftKey: @convention(c) (
    UnsafeMutableRawPointer?, UInt32, UInt32, GdkModifierType, UnsafeMutableRawPointer?
) -> Int32 = { _, key, _, modifiers, data in
    guard key == GDK_KEY_Return || key == GDK_KEY_KP_Enter,
        modifiers.rawValue & GDK_SHIFT_MASK.rawValue == 0, let data else { return 0 }
    MainActor.assumeIsolated { Unmanaged<AppModel>.fromOpaque(data).takeUnretainedValue().send() }
    return 1
}
#endif
