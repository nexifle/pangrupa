// Pangrupa — searchable parts navigator above the conversation.

import PangrupaCore
import PangrupaDesign
import SwiftCrossUI

struct SidebarPanel: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            search
                .padding(.horizontal, 11)
            LocalRegion(source: model.interaction.searchText) {
                let sessions = model.filteredSessions
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Text("Parts").textStyle(Typography.label, model.surface.muted)
                        Spacer(minLength: 0)
                        Text("\(sessions.count) · Stored locally")
                            .textStyle(Typography.caption, model.surface.muted)
                    }
                    .padding(.horizontal, 17)
                    .frame(maxWidth: .infinity, minHeight: 33, maxHeight: 33)
                    list(sessions)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(model.workspacePane)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Button(action: { model.openOverlay(.about) }) {
                Text(UIText.appName)
                    .textStyle(Typography.label, model.surface.text)
                    .padding(.leading, 3)
            }
            .buttonStyle(.plain)
            .pointerMotionTrigger(model)
            .help(UIText.about)
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                WorkspaceTool(model: model, icon: .plus, label: UIText.newPart) { model.newPart() }
                WorkspaceTool(model: model, icon: .gear, label: UIText.settings) { model.openOverlay(.settings) }
            }
            .padding(4)
            .workspaceCapsule(model)
            WorkspaceTool(model: model, icon: .inspector, label: "Hide parts") { model.toggleNavigator() }
                .padding(4)
                .workspaceCapsule(model)
        }
        .padding(.horizontal, 11)
        .frame(maxWidth: .infinity, minHeight: 58, maxHeight: 58)
    }

    private var search: some View {
        HStack(spacing: 8) {
            Glyph(model: model, icon: .search, points: 16, role: .muted)
            TextField(UIText.searchParts, text: $model.searchText)
                .font(.token(Typography.bodySmall))
                .foregroundColor(model.surface.text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32)
        .background(NavigatorField(model: model, radius: 16))
        .fieldFocusRing()
        .padding(.top, 2)
        .padding(.bottom, 8)
    }

    private func list(_ sessions: [PartSession]) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                if sessions.isEmpty {
                    emptyList
                } else {
                    ForEach(sessions) { session in
                        PartRow(model: model, session: session)
                    }
                }
            }
            // Keep both sidebar scrollbars on the same rail; inset only the rows.
            .padding(.horizontal, 11)
        }
        // A scroller with nothing to give the keyboard stays out of the Tab
        // order; one that holds part rows is left exactly as GTK built it.
        .scrollNotFocusable()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    private var emptyList: some View {
        Text(model.sessions.isEmpty ? UIText.noParts : UIText.noMatches)
            .textStyle(Typography.bodySmall, model.surface.muted)
            .lineLimit(2)
            .padding(.horizontal, UILayout.pad4)
            .padding(.top, UILayout.pad8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A translucent field with a fine inner reflection, shared by search and draft.
struct NavigatorField: View {
    let model: AppModel
    let radius: Int

    var body: some View {
        PanelFill(fill: model.workspaceGlass, ring: model.surface.hairline, radius: radius)
            .overlay {
                RoundedRectangle(cornerRadius: UILayout.innerRadius(
                    outer: Double(radius), padding: 1, standalone: Double(radius)))
                    .stroke(model.workspaceShine, style: StrokeStyle(width: 1))
                    .padding(1)
            }
    }
}
struct PartRow: View {
    let model: AppModel
    let session: PartSession

    private static let radius = 8
    private static let inset = 7
    private var isActive: Bool { model.currentSessionID == session.id }

    var body: some View {
        Button(action: { model.selectSession(session.id) }) {
            HStack(spacing: 9) {
                PartThumbnail(model: model, session: session, radius: UILayout.innerRadius(
                    outer: Double(Self.radius), padding: Double(Self.inset), standalone: 16.5))
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.partTitle(session))
                        .textStyle(Typography.label, model.surface.text)
                        .lineLimit(1)
                    Text(model.relativeTime(session.updatedAt))
                        .textStyle(Typography.caption, model.surface.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Self.inset)
            .frame(maxWidth: .infinity, minHeight: 46, maxHeight: 46, alignment: .leading)
            .background(
                PanelFill(fill: isActive ? model.workspaceSelection : Color.clear, radius: Self.radius)
            )
        }
        .buttonStyle(.plain)
        .help(model.partTitle(session))
    }
}
