// Pangrupa — lightweight GTK4 view primitives with zero per-widget CSSProviders.
//
// SwiftCrossUI's `GtkBackend` creates a separate display-wide `GtkCssProvider`
// for every `Text`, `Button`, and `Color`, and mutates a shared display-wide
// provider whenever `Text.lineLimit(_:)` measures a label — invalidating GTK4's
// CSS cascade for the entire window hundreds of times per update.
//
// These views bypass that overhead while staying pure `SwiftCrossUI.View`
// conformers (with standard `#else` fallbacks for non-GTK backends):
// - `FastText`: `Gtk.Label` styled with cached `PangoFontDescription` and
//   `PangoAttrList`, measured with a single shared scratch `PangoLayout` and a
//   bounded size cache.
// - `FastPanelFill`: a single `Gtk.DrawingArea` painting both fill and optional
//   ring in one Cairo pass, with one persistent draw callback.
// - `PlainButton`: a flat `Gtk.Button` sharing one process-wide `CSSProvider`.
// - `WorkspaceHoverSkin`: one theme-synced `CSSProvider` for native CSS
//   `:hover` feedback on toolbar buttons, view options, and export rows.

import PangrupaDesign
import SwiftCrossUI

#if canImport(Gtk)
    import CGtk
    import Gtk
    import GtkBackend
#endif

// MARK: - FastText

struct FastText: View {
    let text: String
    let style: FontStyle
    let color: SwiftCrossUI.Color
    var tabular: Bool = false
    var lineLimit: Int? = nil
    var alignment: HorizontalAlignment = .leading
    var selectable: Bool = false

    init(
        _ text: String,
        style: FontStyle,
        color: SwiftCrossUI.Color,
        tabular: Bool = false,
        lineLimit: Int? = nil,
        alignment: HorizontalAlignment = .leading,
        selectable: Bool = false
    ) {
        self.text = text
        self.style = style
        self.color = color
        self.tabular = tabular
        self.lineLimit = lineLimit
        self.alignment = alignment
        self.selectable = selectable
    }

    func lineLimit(_ limit: Int?) -> FastText {
        var copy = self
        copy.lineLimit = limit
        return copy
    }

    func multilineTextAlignment(_ alignment: HorizontalAlignment) -> FastText {
        var copy = self
        copy.alignment = alignment
        return copy
    }

    func tabular(_ enabled: Bool = true) -> FastText {
        var copy = self
        copy.tabular = enabled
        return copy
    }

    func textSelectionEnabled(_ enabled: Bool = true) -> FastText {
        var copy = self
        copy.selectable = enabled
        return copy
    }

    #if canImport(Gtk)
        typealias Content = Never

        func children<Backend: BaseAppBackend>(
            backend: Backend,
            snapshots: [ViewGraphSnapshotter.NodeSnapshot]?,
            environment: EnvironmentValues
        ) -> any ViewGraphNodeChildren {
            EmptyViewChildren()
        }

        func layoutableChildren<Backend: BaseAppBackend>(
            backend: Backend,
            children: any ViewGraphNodeChildren
        ) -> [LayoutSystem.LayoutableChild] {
            []
        }

        func asWidget<Backend: BaseAppBackend>(
            _ children: any ViewGraphNodeChildren,
            backend: Backend
        ) -> Backend.Widget {
            FastGtkLabel() as! Backend.Widget
        }

        func computeLayout<Backend: BaseAppBackend>(
            _ widget: Backend.Widget,
            children: any ViewGraphNodeChildren,
            proposedSize: ProposedViewSize,
            environment: EnvironmentValues,
            backend: Backend
        ) -> ViewLayoutResult {
            let label = widget as! FastGtkLabel
            let isMono = style.family == .mono || tabular
            let fontKey = FastPangoCache.FontKey(
                sizeBits: style.size.bitPattern,
                weight: style.weight.pangoWeight,
                isMono: isMono
            )
            let proposedWidth = proposedSize.width.flatMap {
                $0 == .infinity ? nil : $0
            }.map { max(1, Int($0.rounded())) }
            let proposedHeight = proposedSize.height.flatMap {
                $0 == .infinity ? nil : $0
            }.map { max(1, Int($0.rounded())) }

            var measured = FastPangoCache.measure(
                text: text,
                fontKey: fontKey,
                lineLimit: lineLimit,
                proposedWidth: proposedWidth,
                proposedHeight: proposedHeight,
                widget: label.widgetPointer
            )
            if proposedSize.width == 0 && measured.x == 1 {
                measured.x = 0
            }
            return ViewLayoutResult.leafView(size: ViewSize(Double(measured.x), Double(measured.y)))
        }

        func commit<Backend: BaseAppBackend>(
            _ widget: Backend.Widget,
            children: any ViewGraphNodeChildren,
            layout: ViewLayoutResult,
            environment: EnvironmentValues,
            backend: Backend
        ) {
            let label = widget as! FastGtkLabel
            let resolved = color.resolve(in: environment)
            let isMono = style.family == .mono || tabular
            let useTabular = tabular || style.tabularDigits
            let fontKey = FastPangoCache.FontKey(
                sizeBits: style.size.bitPattern,
                weight: style.weight.pangoWeight,
                isMono: isMono
            )
            let attrKey = FastPangoCache.AttrKey(
                fontKey: fontKey,
                r: FastPangoCache.toUInt16(resolved.red),
                g: FastPangoCache.toUInt16(resolved.green),
                b: FastPangoCache.toUInt16(resolved.blue),
                a: FastPangoCache.toUInt16(resolved.opacity),
                tabular: useTabular
            )
            label.apply(
                text: text,
                attrKey: attrKey,
                lineLimit: lineLimit,
                alignment: alignment,
                selectable: selectable,
                size: SIMD2(Int(layout.size.width.rounded()), Int(layout.size.height.rounded()))
            )
        }
    #else
        var body: some View {
            let font = tabular ? Font.token(style).tabularDigits() : Font.token(style)
            let base = Text(text)
                .font(font)
                .foregroundColor(color)
                .multilineTextAlignment(alignment)
            if let lineLimit {
                base.lineLimit(lineLimit)
            } else {
                base
            }
        }
    #endif
}

// MARK: - FastPanelFill & SolidFill

struct FastPanelFill: View {
    let fill: SwiftCrossUI.Color
    var ring: SwiftCrossUI.Color? = nil
    var radius: Double = 0
    var lineWidth: Double = Metrics.raisedRingWidth

    #if canImport(Gtk)
        typealias Content = Never

        func children<Backend: BaseAppBackend>(
            backend: Backend,
            snapshots: [ViewGraphSnapshotter.NodeSnapshot]?,
            environment: EnvironmentValues
        ) -> any ViewGraphNodeChildren {
            EmptyViewChildren()
        }

        func layoutableChildren<Backend: BaseAppBackend>(
            backend: Backend,
            children: any ViewGraphNodeChildren
        ) -> [LayoutSystem.LayoutableChild] {
            []
        }

        func asWidget<Backend: BaseAppBackend>(
            _ children: any ViewGraphNodeChildren,
            backend: Backend
        ) -> Backend.Widget {
            FastPanelWidget() as! Backend.Widget
        }

        func computeLayout<Backend: BaseAppBackend>(
            _ widget: Backend.Widget,
            children: any ViewGraphNodeChildren,
            proposedSize: ProposedViewSize,
            environment: EnvironmentValues,
            backend: Backend
        ) -> ViewLayoutResult {
            ViewLayoutResult.leafView(
                size: proposedSize.replacingUnspecifiedDimensions(by: ViewSize(10, 10))
            )
        }

        func commit<Backend: BaseAppBackend>(
            _ widget: Backend.Widget,
            children: any ViewGraphNodeChildren,
            layout: ViewLayoutResult,
            environment: EnvironmentValues,
            backend: Backend
        ) {
            let panel = widget as! FastPanelWidget
            let resolvedFill = fill.resolve(in: environment)
            let resolvedRing = ring?.resolve(in: environment)
            panel.update(
                fill: resolvedFill,
                ring: resolvedRing,
                radius: radius,
                lineWidth: lineWidth,
                size: SIMD2(Int(layout.size.width.rounded()), Int(layout.size.height.rounded()))
            )
        }
    #else
        var body: some View {
            RoundedRectangle(cornerRadius: radius)
                .fill(fill)
                .overlay {
                    if let ring {
                        RoundedRectangle(cornerRadius: radius)
                            .stroke(ring, style: StrokeStyle(width: lineWidth))
                    }
                }
        }
    #endif
}

func SolidFill(_ color: SwiftCrossUI.Color) -> some View {
    PanelFill(fill: color, radius: 0)
}

// MARK: - PlainButton

struct PlainButton<Label: View>: View {
    let action: @MainActor () -> Void
    let label: Label

    init(
        action: @escaping @MainActor () -> Void,
        @ViewBuilder label: () -> Label
    ) {
        self.action = action
        self.label = label()
    }

    #if canImport(Gtk)
        var body: TupleView1<Label> {
            label
        }

        func asWidget<Backend: BaseAppBackend>(
            _ children: any ViewGraphNodeChildren,
            backend: Backend
        ) -> Backend.Widget {
            let content = defaultAsWidget(children, backend: backend) as! Gtk.Widget
            content.horizontalAlignment = .center
            content.verticalAlignment = .center
            return FastGtkButton(contentWidget: content) as! Backend.Widget
        }

        func computeLayout<Backend: BaseAppBackend>(
            _ widget: Backend.Widget,
            children: any ViewGraphNodeChildren,
            proposedSize: ProposedViewSize,
            environment: EnvironmentValues,
            backend: Backend
        ) -> ViewLayoutResult {
            let button = widget as! FastGtkButton
            let result = defaultComputeLayout(
                button.contentWidget as! Backend.Widget,
                children: children,
                proposedSize: proposedSize,
                environment: environment,
                backend: backend
            )
            return ViewLayoutResult.leafView(size: result.size).with(\.isNeverFocusable, false)
        }

        func commit<Backend: BaseAppBackend>(
            _ widget: Backend.Widget,
            children: any ViewGraphNodeChildren,
            layout: ViewLayoutResult,
            environment: EnvironmentValues,
            backend: Backend
        ) {
            let button = widget as! FastGtkButton
            defaultCommit(
                button.contentWidget as! Backend.Widget,
                children: children,
                layout: layout,
                environment: environment,
                backend: backend
            )
            button.apply(
                action: action,
                enabled: environment.isEnabled,
                size: SIMD2(Int(layout.size.width.rounded()), Int(layout.size.height.rounded()))
            )
        }
    #else
        var body: some View {
            Button(action: action, label: { label })
                .buttonStyle(.plain)
        }
    #endif
}

// MARK: - GTK4 Backing Implementation

#if canImport(Gtk)

    extension FastText {
        var body: Never {
            preconditionFailure("FastText renders directly on GTK")
        }
    }

    extension FastPanelFill {
        var body: Never {
            preconditionFailure("FastPanelFill renders directly on GTK")
        }
    }

    private extension FontWeight {
        var pangoWeight: PangoWeight {
            switch self {
            case .regular: return PangoWeight(rawValue: 500)
            case .medium: return PangoWeight(rawValue: 600)
            case .semibold: return PangoWeight(rawValue: 700)
            case .bold: return PangoWeight(rawValue: 700)
            }
        }
    }

    @MainActor
    enum FastPangoCache {
        struct FontKey: Hashable {
            let sizeBits: UInt64
            let weight: UInt32
            let isMono: Bool

            init(sizeBits: UInt64, weight: PangoWeight, isMono: Bool) {
                self.sizeBits = sizeBits
                self.weight = weight.rawValue
                self.isMono = isMono
            }
        }

        struct AttrKey: Hashable {
            let fontKey: FontKey
            let r: UInt16
            let g: UInt16
            let b: UInt16
            let a: UInt16
            let tabular: Bool
        }

        struct MeasureKey: Hashable {
            let text: String
            let fontKey: FontKey
            let lineLimit: Int?
            let proposedWidth: Int?
            let proposedHeight: Int?
        }

        private static var fontCache: [FontKey: OpaquePointer] = [:]
        private static var attrCache: [AttrKey: OpaquePointer] = [:]
        private static var measureCache: [MeasureKey: SIMD2<Int>] = [:]
        private static var lineLimitHeightCache: [LineLimitKey: Int] = [:]
        private static var scratchContext: OpaquePointer?
        private static var scratchLayout: OpaquePointer?

        private struct LineLimitKey: Hashable {
            let fontKey: FontKey
            let lines: Int
        }

        static func toUInt16(_ component: Float) -> UInt16 {
            let clamped = max(0, min(1, component))
            return UInt16((clamped * 65535).rounded())
        }

        static func fontDescription(for key: FontKey) -> OpaquePointer {
            if let cached = fontCache[key] { return cached }
            let desc = pango_font_description_new()!
            let family = key.isMono ? "monospace" : Typography.sansFamily
            family.withCString { cStr in
                pango_font_description_set_family(desc, cStr)
            }
            pango_font_description_set_weight(desc, PangoWeight(rawValue: key.weight))
            let size = Double(bitPattern: key.sizeBits)
            pango_font_description_set_absolute_size(desc, size * Double(PANGO_SCALE))
            fontCache[key] = desc
            return desc
        }

        static func attributes(for key: AttrKey) -> OpaquePointer {
            if let cached = attrCache[key] { return cached }
            let list = pango_attr_list_new()!
            let desc = fontDescription(for: key.fontKey)
            pango_attr_list_insert(list, pango_attr_font_desc_new(desc))
            pango_attr_list_insert(list, pango_attr_foreground_new(key.r, key.g, key.b))
            if key.a < 65535 {
                pango_attr_list_insert(list, pango_attr_foreground_alpha_new(key.a))
            }
            if key.tabular {
                "tnum=1".withCString { cStr in
                    pango_attr_list_insert(list, pango_attr_font_features_new(cStr))
                }
            }
            attrCache[key] = list
            return list
        }

        static func measure(
            text: String,
            fontKey: FontKey,
            lineLimit: Int?,
            proposedWidth: Int?,
            proposedHeight: Int?,
            widget: UnsafeMutablePointer<GtkWidget>
        ) -> SIMD2<Int> {
            let key = MeasureKey(
                text: text,
                fontKey: fontKey,
                lineLimit: lineLimit,
                proposedWidth: proposedWidth,
                proposedHeight: proposedHeight
            )
            if let cached = measureCache[key] {
                return cached
            }
            if measureCache.count > 4096 {
                measureCache.removeAll(keepingCapacity: true)
            }
            let layout = sharedLayout(from: widget)
            pango_layout_set_font_description(layout, fontDescription(for: fontKey))
            pango_layout_set_wrap(layout, PANGO_WRAP_WORD_CHAR)
            if let lineLimit, lineLimit == 1 {
                pango_layout_set_single_paragraph_mode(layout, 1)
                pango_layout_set_ellipsize(layout, PANGO_ELLIPSIZE_END)
                pango_layout_set_width(layout, proposedWidth.map { Int32(clamping: $0) * PANGO_SCALE } ?? -1)
                pango_layout_set_height(layout, -1)
            } else {
                pango_layout_set_single_paragraph_mode(layout, 0)
                pango_layout_set_ellipsize(layout, proposedHeight == nil ? PANGO_ELLIPSIZE_NONE : PANGO_ELLIPSIZE_END)
                pango_layout_set_width(layout, proposedWidth.map { Int32(clamping: $0) * PANGO_SCALE } ?? -1)
                pango_layout_set_height(layout, proposedHeight.map { Int32(clamping: $0) * PANGO_SCALE } ?? -1)
            }
            text.withCString { cStr in
                pango_layout_set_text(layout, cStr, Int32(text.utf8.count))
            }
            var w: Int32 = 0
            var h: Int32 = 0
            pango_layout_get_pixel_size(layout, &w, &h)
            if let lineLimit, lineLimit > 1 {
                let cap = lineLimitHeight(fontKey: fontKey, lines: lineLimit, widget: widget)
                h = min(h, Int32(clamping: cap))
            }
            let result = SIMD2(Int(w), Int(h))
            measureCache[key] = result
            return result
        }

        private static func lineLimitHeight(
            fontKey: FontKey,
            lines: Int,
            widget: UnsafeMutablePointer<GtkWidget>
        ) -> Int {
            let key = LineLimitKey(fontKey: fontKey, lines: lines)
            if let cached = lineLimitHeightCache[key] {
                return cached
            }
            let layout = sharedLayout(from: widget)
            pango_layout_set_font_description(layout, fontDescription(for: fontKey))
            pango_layout_set_single_paragraph_mode(layout, 0)
            pango_layout_set_wrap(layout, PANGO_WRAP_WORD_CHAR)
            pango_layout_set_ellipsize(layout, PANGO_ELLIPSIZE_NONE)
            pango_layout_set_width(layout, -1)
            pango_layout_set_height(layout, -1)
            let sample = Array(repeating: "a", count: lines).joined(separator: "\n")
            sample.withCString { cStr in
                pango_layout_set_text(layout, cStr, Int32(sample.utf8.count))
            }
            var w: Int32 = 0
            var h: Int32 = 0
            pango_layout_get_pixel_size(layout, &w, &h)
            let height = Int(h)
            lineLimitHeightCache[key] = height
            return height
        }

        private static func sharedLayout(from widget: UnsafeMutablePointer<GtkWidget>) -> OpaquePointer {
            if let scratchLayout { return scratchLayout }
            let ctx = gtk_widget_get_pango_context(widget)!
            g_object_ref(UnsafeMutableRawPointer(ctx))
            scratchContext = ctx
            let layout = pango_layout_new(ctx)!
            scratchLayout = layout
            return layout
        }
    }

    @MainActor
    private final class FastGtkLabel: Gtk.Label {
        private var lastText: String?
        private var lastAttrKey: FastPangoCache.AttrKey?
        private var lastLineLimit: Int?? = .none
        private var hasLineLimit = false
        private var lastAlignment: HorizontalAlignment?
        private var lastSelectable: Bool?
        private var lastSize: SIMD2<Int> = SIMD2(-1, -1)

        init() {
            super.init(gtk_label_new(""))
            let ptr = OpaquePointer(widgetPointer)
            gtk_label_set_yalign(ptr, 0)
            gtk_label_set_wrap_mode(ptr, PANGO_WRAP_WORD_CHAR)
        }

        func apply(
            text: String,
            attrKey: FastPangoCache.AttrKey,
            lineLimit: Int?,
            alignment: HorizontalAlignment,
            selectable: Bool,
            size: SIMD2<Int>
        ) {
            let ptr = OpaquePointer(widgetPointer)
            if lastText != text {
                lastText = text
                text.withCString { cStr in
                    gtk_label_set_text(ptr, cStr)
                }
            }
            if lastAttrKey != attrKey {
                lastAttrKey = attrKey
                gtk_label_set_attributes(ptr, FastPangoCache.attributes(for: attrKey))
            }
            if !hasLineLimit || lastLineLimit != .some(lineLimit) {
                hasLineLimit = true
                lastLineLimit = .some(lineLimit)
                if let lineLimit {
                    gtk_label_set_single_line_mode(ptr, lineLimit == 1 ? 1 : 0)
                    gtk_label_set_wrap(ptr, lineLimit == 1 ? 0 : 1)
                    gtk_label_set_lines(ptr, Int32(lineLimit))
                    gtk_label_set_ellipsize(ptr, PANGO_ELLIPSIZE_END)
                } else {
                    gtk_label_set_single_line_mode(ptr, 0)
                    gtk_label_set_wrap(ptr, 1)
                    gtk_label_set_lines(ptr, -1)
                    gtk_label_set_ellipsize(ptr, PANGO_ELLIPSIZE_NONE)
                }
            }
            if lastAlignment != alignment {
                lastAlignment = alignment
                switch alignment {
                case .leading:
                    gtk_label_set_xalign(ptr, 0)
                    gtk_label_set_justify(ptr, GTK_JUSTIFY_LEFT)
                case .center:
                    gtk_label_set_xalign(ptr, 0.5)
                    gtk_label_set_justify(ptr, GTK_JUSTIFY_CENTER)
                case .trailing:
                    gtk_label_set_xalign(ptr, 1)
                    gtk_label_set_justify(ptr, GTK_JUSTIFY_RIGHT)
                }
            }
            if lastSelectable != selectable {
                lastSelectable = selectable
                gtk_label_set_selectable(ptr, selectable ? 1 : 0)
            }
            if lastSize != size {
                lastSize = size
                gtk_widget_set_size_request(widgetPointer, gint(size.x), gint(size.y))
            }
        }
    }

    @MainActor
    private final class FastPanelWidget: Gtk.DrawingArea {
        private var fill = SwiftCrossUI.Color.Resolved(red: 0, green: 0, blue: 0, opacity: 0)
        private var ring: SwiftCrossUI.Color.Resolved?
        private var radius: Double = 0
        private var lineWidth: Double = 1
        private var lastSize: SIMD2<Int> = SIMD2(-1, -1)

        init() {
            super.init(gtk_drawing_area_new())
            gtk_widget_set_can_target(widgetPointer, 0)
            gtk_widget_set_focusable(widgetPointer, 0)
            setDrawFunc { [weak self] cairo, width, height in
                MainActor.assumeIsolated {
                    guard let self, width > 0, height > 0 else { return }
                    self.paint(cairo, width: Double(width), height: Double(height))
                }
            }
        }

        func update(
            fill: SwiftCrossUI.Color.Resolved,
            ring: SwiftCrossUI.Color.Resolved?,
            radius: Double,
            lineWidth: Double,
            size: SIMD2<Int>
        ) {
            let changed =
                self.fill != fill
                || self.ring != ring
                || self.radius != radius
                || self.lineWidth != lineWidth
            if changed {
                self.fill = fill
                self.ring = ring
                self.radius = radius
                self.lineWidth = lineWidth
                gtk_widget_queue_draw(widgetPointer)
            }
            if lastSize != size {
                lastSize = size
                gtk_widget_set_size_request(widgetPointer, gint(size.x), gint(size.y))
            }
        }

        private func paint(_ cairo: OpaquePointer, width: Double, height: Double) {
            let hasFill = fill.opacity > 0.001
            let hasRing = (ring?.opacity ?? 0) > 0.001 && lineWidth > 0
            guard hasFill || hasRing else { return }

            if hasFill {
                addPath(cairo, x: 0, y: 0, w: width, h: height, r: radius)
                cairo_set_source_rgba(
                    cairo,
                    Double(fill.red),
                    Double(fill.green),
                    Double(fill.blue),
                    Double(fill.opacity)
                )
                cairo_fill(cairo)
            }
            if hasRing, let ring {
                let inset = lineWidth * 0.5
                let w = max(0, width - lineWidth)
                let h = max(0, height - lineWidth)
                let r = max(0, radius - inset)
                addPath(cairo, x: inset, y: inset, w: w, h: h, r: r)
                cairo_set_line_width(cairo, lineWidth)
                cairo_set_source_rgba(
                    cairo,
                    Double(ring.red),
                    Double(ring.green),
                    Double(ring.blue),
                    Double(ring.opacity)
                )
                cairo_stroke(cairo)
            }
        }

        private func addPath(
            _ cairo: OpaquePointer,
            x: Double,
            y: Double,
            w: Double,
            h: Double,
            r: Double
        ) {
            let radius = min(max(0, r), min(w, h) * 0.5)
            if radius <= 0.01 {
                cairo_rectangle(cairo, x, y, w, h)
                return
            }
            let right = x + w
            let bottom = y + h
            let pi = Double.pi
            cairo_new_sub_path(cairo)
            cairo_arc(cairo, right - radius, y + radius, radius, -pi * 0.5, 0)
            cairo_arc(cairo, right - radius, bottom - radius, radius, 0, pi * 0.5)
            cairo_arc(cairo, x + radius, bottom - radius, radius, pi * 0.5, pi)
            cairo_arc(cairo, x + radius, y + radius, radius, pi, pi * 1.5)
            cairo_close_path(cairo)
        }
    }

    @MainActor
    private enum PlainButtonStyle {
        static let provider: CSSProvider = {
            let sheet = CSSProvider(priority: FieldSkin.styleProviderPriority)
            sheet.loadCss(from: """
                button.pangrupa-btn {
                    min-width: 0px;
                    min-height: 0px;
                    padding: 0px;
                    background: transparent;
                    border: none;
                    box-shadow: none;
                }
                button.pangrupa-btn:active,
                button.pangrupa-btn.keyboard-activating {
                    opacity: 0.80;
                }
                button.pangrupa-btn:focus {
                    border-radius: 0px;
                }
                button.pangrupa-btn:disabled {
                    opacity: 0.5;
                }
                """)
            return sheet
        }()
    }

    @MainActor
    private final class FastGtkButton: Gtk.Button {
        let contentWidget: Gtk.Widget
        private var onClick: (@MainActor () -> Void)?
        private var lastEnabled: Bool?
        private var lastSize: SIMD2<Int> = SIMD2(-1, -1)

        init(contentWidget: Gtk.Widget) {
            self.contentWidget = contentWidget
            super.init(gtk_button_new())
            _ = PlainButtonStyle.provider
            gtk_widget_add_css_class(widgetPointer, "pangrupa-btn")
            gtk_widget_add_css_class(widgetPointer, "flat")
            gtk_widget_set_focusable(widgetPointer, 1)
            gtk_button_set_child(
                UnsafeMutableRawPointer(widgetPointer).assumingMemoryBound(to: GtkButton.self),
                contentWidget.widgetPointer
            )
            let handler: @convention(c) (UnsafeMutablePointer<GtkButton>, UnsafeMutableRawPointer) -> Void = {
                _, data in
                MainActor.assumeIsolated {
                    Unmanaged<FastGtkButton>.fromOpaque(data).takeUnretainedValue().onClick?()
                }
            }
            g_signal_connect_data(
                UnsafeMutableRawPointer(widgetPointer),
                "clicked",
                unsafeBitCast(handler, to: GCallback.self),
                Unmanaged.passUnretained(self).toOpaque(),
                nil,
                GConnectFlags(rawValue: 0)
            )
        }

        func apply(
            action: @escaping @MainActor () -> Void,
            enabled: Bool,
            size: SIMD2<Int>
        ) {
            onClick = action
            if lastEnabled != enabled {
                lastEnabled = enabled
                gtk_widget_set_sensitive(widgetPointer, enabled ? 1 : 0)
            }
            if lastSize != size {
                lastSize = size
                gtk_widget_set_size_request(widgetPointer, gint(size.x), gint(size.y))
            }
        }
    }

    // MARK: - Native GTK4 CSS hover skin (zero SwiftCrossUI relayout on hover)

    @MainActor
    enum WorkspaceHoverSkin {
        private static var provider: CSSProvider?
        private static var currentCSS: String?

        static func apply(isDark: Bool) {
            let theme = Theme.of(isDark: isDark)
            let colors = theme.colors
            let toolRadius = UILayout.workspaceToolRadius
            let group = FieldSkin.cssColor(theme.workspaceGroup)
            let selection = FieldSkin.cssColor(theme.workspaceSelection)
            let hairline = FieldSkin.cssColor(colors.border)
            let shine = FieldSkin.cssColor(theme.workspaceShine)
            let accentFill = FieldSkin.cssColor(colors.accentFill.multiplyingAlpha(0.91))
            let accentFillHover = FieldSkin.cssColor(colors.accentFill)
            let viewOptBase = FieldSkin.cssColor(theme.workspaceGroup.multiplyingAlpha(0.80))
            let viewOptRadius = Int(UILayout.innerRadius(
                outer: Double(UILayout.panelRadius),
                padding: Double(UILayout.pad12),
                standalone: Double(UILayout.controlRadius)
            ).rounded())
            let exportRadius = Int(UILayout.innerRadius(
                outer: Double(UILayout.panelRadius),
                padding: Double(UILayout.pad6),
                standalone: Double(UILayout.controlRadius)
            ))
            let sheet = """
                button.pangrupa-hover-tool {
                    border-radius: \(toolRadius)px;
                    transition: none;
                }
                button.pangrupa-hover-tool:hover:not(:disabled) {
                    background-color: \(group);
                    box-shadow: inset 0 0 0 1px \(hairline);
                }
                button.pangrupa-hover-tool.is-active {
                    background-color: \(selection);
                }
                button.pangrupa-hover-tool.is-active:hover:not(:disabled) {
                    background-color: \(selection);
                    box-shadow: inset 0 0 0 1px \(hairline);
                }
                button.pangrupa-hover-viewopt {
                    background-color: \(viewOptBase);
                    border-radius: \(viewOptRadius)px;
                    transition: none;
                }
                button.pangrupa-hover-viewopt:hover:not(:disabled) {
                    background-color: \(selection);
                    box-shadow: inset 0 0 0 1px \(shine);
                }
                button.pangrupa-hover-viewopt.is-active {
                    background-color: \(accentFill);
                    box-shadow: inset 0 0 0 1px \(shine);
                }
                button.pangrupa-hover-viewopt.is-active:hover:not(:disabled) {
                    background-color: \(accentFillHover);
                    box-shadow: inset 0 0 0 1px \(shine);
                }
                button.pangrupa-hover-export {
                    border-radius: \(exportRadius)px;
                    transition: none;
                }
                button.pangrupa-hover-export:hover:not(:disabled) {
                    background-color: \(selection);
                }
                """
            guard sheet != currentCSS else { return }
            currentCSS = sheet
            guard gdk_display_get_default() != nil else { return }
            let target: CSSProvider
            if let existing = provider {
                target = existing
            } else {
                target = CSSProvider(priority: FieldSkin.styleProviderPriority)
                provider = target
            }
            target.loadCss(from: sheet)
        }

        static func installIfNeeded() {
            guard provider == nil, let currentCSS, gdk_display_get_default() != nil else { return }
            let target = CSSProvider(priority: FieldSkin.styleProviderPriority)
            target.loadCss(from: currentCSS)
            provider = target
        }

        static func applyClass(_ cssClass: String, active: Bool? = nil, to widget: UnsafeMutablePointer<GtkWidget>) {
            installIfNeeded()
            let target = firstButton(in: widget) ?? widget
            if gtk_widget_has_css_class(target, cssClass) == 0 {
                gtk_widget_add_css_class(target, cssClass)
            }
            if let active {
                let hasActive = gtk_widget_has_css_class(target, "is-active") != 0
                if active && !hasActive {
                    gtk_widget_add_css_class(target, "is-active")
                } else if !active && hasActive {
                    gtk_widget_remove_css_class(target, "is-active")
                }
            }
        }

        private static func firstButton(in root: UnsafeMutablePointer<GtkWidget>, depth: Int = 0) -> UnsafeMutablePointer<GtkWidget>? {
            let instance = UnsafeMutableRawPointer(root).assumingMemoryBound(to: GTypeInstance.self)
            if g_type_check_instance_is_a(instance, gtk_button_get_type()) != 0 {
                return root
            }
            guard depth < 8 else { return nil }
            var child = gtk_widget_get_first_child(root)
            while let current = child {
                if let found = firstButton(in: current, depth: depth + 1) {
                    return found
                }
                child = gtk_widget_get_next_sibling(current)
            }
            return nil
        }
    }

#else

    @MainActor
    enum WorkspaceHoverSkin {
        static func apply(isDark: Bool) {}
    }

#endif
