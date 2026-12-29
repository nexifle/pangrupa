// Pangrupa — centre-column header and shared workspace controls.
import PangrupaDesign
import SwiftCrossUI

struct TopBar: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(spacing: UILayout.pad8) {
            if !model.navigatorVisible {
                WorkspaceTool(model: model, icon: .inspector, label: "Show parts") {
                    model.toggleNavigator()
                }
                .padding(4)
                .workspaceCapsule(model)
                .shellEntrance(model, edge: .topbarReveal)
            }
            VStack(alignment: .leading, spacing: 1) {
                FastText(model.currentTitle, style: Typography.button, color: model.surface.text, lineLimit: 1)
                    .help(model.currentTitle)
                if !model.chatVisible, let notice = model.notice {
                    FastText(notice, style: Typography.caption, color: model.surface.text, lineLimit: 1).help(notice)
                } else if let figures = model.model?.mesh, figures.isComplete {
                    FastText(Display.bbox(figures), style: Typography.caption, color: model.surface.muted, lineLimit: 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 2) {
                WorkspaceTool(model: model, icon: .chat,
                    label: model.chatVisible ? "Hide conversation" : "Show conversation",
                    active: model.chatVisible) { model.toggleChat() }
                WorkspaceTool(model: model, icon: model.isDark ? .sun : .moon,
                    label: model.isDark ? UIText.lightTheme : UIText.darkTheme) { model.toggleTheme() }
            }
            .padding(4)
            .workspaceCapsule(model)
            exportButton
            if !model.inspectorVisible {
                WorkspaceTool(model: model, icon: .inspector, label: "Show inspector") {
                    model.toggleInspector()
                }
                .padding(4)
                .workspaceCapsule(model)
                .shellEntrance(model, edge: .topbarReveal)
            }
        }
        .padding(.horizontal, UILayout.pad16)
    }

    private var exportButton: some View {
        PlainButton(action: { toggleViewportPopover(.export, model: model) }) {
            HStack(spacing: UILayout.pad6) {
                Glyph(model: model, icon: .upload, points: 17, role: .ink)
                FastText(UIText.export, style: Typography.label, color: model.surface.text, lineLimit: 1)
            }
            .frame(width: 84, height: 30)
        }
        .workspaceFeedback(model, enabled: model.model != nil)
        .padding(UILayout.pad4)
        .workspaceCapsule(model)
        .pointerMotionTrigger(model)
        .disabled(model.model == nil)
    }
}

/// A finite button label even during the toolkit's infinite measuring proposal.
struct WorkspaceTool: View {
    let model: AppModel
    let icon: Icon
    let label: String
    var active = false
    let action: @MainActor @Sendable () -> Void

    var body: some View {
        PlainButton(action: action) {
            Glyph(model: model, icon: icon, points: 17, role: .ink)
                .frame(width: 30, height: 30)
        }
        .workspaceFeedback(model, active: active)
        .pointerMotionTrigger(model)
        .help(label)
    }
}

/// One translucent tint per control, over the toolbar's shared glass. Hover is
/// handled natively by GTK CSS (`:hover`) on Linux — zero layout pass or timer.
#if canImport(Gtk)
import Gtk
#endif
private struct WorkspaceFeedback<Content: View>: View {
    let content: Content
    let model: AppModel
    let active: Bool
    let enabled: Bool
    let inset: Int
    #if !canImport(Gtk)
    @State private var hovering = false
    #endif

    var body: some View {
        #if canImport(Gtk)
        content
            .inspect([.onCreate, .afterUpdate]) { (widget: Gtk.Widget) in
                WorkspaceHoverSkin.applyClass("pangrupa-hover-tool", active: active, to: widget.widgetPointer)
            }
        #else
        content
            .background(PanelFill(
                fill: active ? model.workspaceSelection : (hovering && enabled ? model.workspaceGroup : Color.clear),
                ring: hovering && enabled ? model.surface.hairline : nil,
                radius: UILayout.workspaceToolRadius).padding(inset))
            .onHover { hovering = $0 }
        #endif
    }
}
extension View {
    func workspaceFeedback(
        _ model: AppModel, active: Bool = false, enabled: Bool = true, inset: Int = 0
    ) -> some View {
        WorkspaceFeedback(content: self, model: model, active: active, enabled: enabled, inset: inset)
    }
    func workspaceCapsule(_ model: AppModel) -> some View {
        background(
            PanelFill(fill: model.workspaceFloatingGlass, ring: model.surface.hairline, radius: UILayout.workspaceCapsuleRadius)
                .overlay {
                    if !WorkspaceBackdrop.supported {
                        PanelFill(fill: Color.clear, ring: model.workspaceShine, radius: UILayout.workspaceShineRadius)
                            .padding(1)
                    }
                }
                .workspaceBlur(radius: UILayout.workspaceCapsuleRadius)
        )
        .workspaceCapsuleFeedback()
    }
}

/// One compact provider row. Even during an unconstrained measurement the
/// button labels receive a finite width derived from the actual sheet.
struct SegmentedChoice: View {
    let surface: Surface
    let columnWidth: Double
    let options: [(label: String, value: String)]
    let selection: String
    let onSelect: (String) -> Void

    private var cellWidth: Double {
        UILayout.segmentWidth(count: options.count, width: columnWidth)
    }

    var body: some View {
        HStack(spacing: UILayout.pad4) {
            ForEach(options.indices, id: \.self) { index in
                segment(options[index])
            }
        }
        .padding(UILayout.pad4)
        .frame(width: columnWidth)
        .background(PanelFill(fill: Color(token: surface.theme.workspaceGroup), radius: UILayout.controlRadius))
    }

    private func segment(_ option: (label: String, value: String)) -> some View {
        PlainButton(action: { onSelect(option.value) }) {
            FastText(option.label, style: Typography.buttonSmall, color: surface.text, lineLimit: 1)
                .frame(width: cellWidth, height: Metrics.buttonHeightSmall)
                .background(
                    PanelFill(
                        fill: option.value == selection
                            ? Color(token: Palette.white.opacity(surface.isDark ? 0.14 : 0.80)) : Color.clear,
                        ring: option.value == selection ? surface.hairline : nil,
                        radius: UILayout.segmentRadius
                    )
                )
        }
        // The neutral selection uses the same keyboard ring as its neighbours.
        .help(option.label)
    }
}
