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
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(model.currentTitle)
                    .textStyle(Typography.button, model.surface.text)
                    .lineLimit(1)
                    .help(model.currentTitle)
                if !model.chatVisible, let notice = model.notice {
                    Text(notice).textStyle(Typography.caption, model.surface.text).lineLimit(1).help(notice)
                } else if let figures = model.model?.mesh, figures.isComplete {
                    Text(Display.bbox(figures))
                        .textStyle(Typography.caption, model.surface.muted)
                        .lineLimit(1)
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
            }
        }
        .padding(.horizontal, UILayout.pad16)
    }

    private var exportButton: some View {
        Button(action: { toggleViewportPopover(.export, model: model) }) {
            HStack(spacing: UILayout.pad6) {
                Glyph(model: model, icon: .upload, points: 17, role: .ink)
                Text(UIText.export).textStyle(Typography.label, model.surface.text).lineLimit(1)
            }
            .frame(width: 92, height: 38)
        }
        .buttonStyle(.plain)
        .workspaceFeedback(model, enabled: model.model != nil, inset: UILayout.pad4)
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
        Button(action: action) {
            Glyph(model: model, icon: icon, points: 17, role: .ink)
                .frame(width: 30, height: 30)
        }
        .buttonStyle(.plain)
        .workspaceFeedback(model, active: active)
        .pointerMotionTrigger(model)
        .help(label)
    }
}

/// One translucent tint per control, over the toolbar's shared glass. Hover is
/// local to this label: no workspace publication, timer or camera invalidation.
private struct WorkspaceFeedback<Content: View>: View {
    let content: Content
    let model: AppModel
    let active: Bool
    let enabled: Bool
    let inset: Int
    @State private var hovering = false

    var body: some View {
        content
            .background(PanelFill(
                fill: active ? model.workspaceSelection : (hovering && enabled ? model.workspaceGroup : Color.clear),
                ring: hovering && enabled ? model.surface.hairline : nil,
                radius: UILayout.workspaceToolRadius).padding(inset))
            .onHover { hovering = $0 }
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
        Button(action: { onSelect(option.value) }) {
            Text(option.label)
                .textStyle(Typography.buttonSmall, surface.text)
                .lineLimit(1)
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
        .buttonStyle(.plain)
        // The neutral selection uses the same keyboard ring as its neighbours.
        .help(option.label)
    }
}
