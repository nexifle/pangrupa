// The navigator shows the last successful build, independent of viewport pose.
import Foundation
import ImageFormats
import PangrupaCore
import PangrupaDesign
import PangrupaGeometry
import SwiftCrossUI

struct PartThumbnail: View {
    let model: AppModel
    let session: PartSession
    let radius: Double
    @State private var thumbnail: PreviewImage? = nil

    var body: some View {
        let key = ThumbnailKey(session: session, selectedBuild: model.currentSessionID == session.id ? model.model?.id : nil, dark: model.isDark)
        RoundedRectangle(cornerRadius: radius)
            .fill(model.workspaceCanvas)
            .overlay {
                if let thumbnail {
                    SwiftCrossUI.Image(thumbnail.image)
                } else {
                    Glyph(model: model, icon: .cube, points: 17, role: .muted)
                }
            }
            .frame(width: 33, height: 33)
            .task(id: key, priority: .utility) {
                let image = await ThumbnailCache.shared.image(workspace: model.workspace, key: key)
                if !Task.isCancelled { thumbnail = image }
            }
    }
}

private struct ThumbnailKey: Equatable, Sendable {
    let session: PartSession
    let selectedBuild: String?
    let dark: Bool
}
/// Serialise mesh loading off the UI thread. Search can destroy and recreate
/// rows; key their tiny rendered images by immutable build and theme.
private actor ThumbnailCache {
    static let shared = ThumbnailCache()
    private var images: [String: PreviewImage] = [:]

    func image(workspace: Workspace, key request: ThumbnailKey) -> PreviewImage? {
        let dark = request.dark
        guard !Task.isCancelled,
            let id = request.selectedBuild ?? workspace.latestModel(sessionID: request.session.id)?.id,
            let url = workspace.modelFileURL(modelID: id, filename: "model.stl") else { return nil }
        let key = "\(url.path)|\(dark)"
        if let cached = images[key] { return cached }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
            let mesh = try? STLImport.load(data), !Task.isCancelled else { return nil }
        let base = ViewportRenderer.modelColour
        let bg = Theme.of(isDark: dark).workspaceCanvas
        var style = RenderStyle(background: Vec3(bg.r, bg.g, bg.b),
                                baseColor: Vec3(base.r, base.g, base.b), showEdges: false)
        style.matteKey = ViewportRenderer.matteKey
        let camera = ViewportGeometry.initialCamera(target: mesh.bbox.center)
        var bitmap = MeshRaster.render(mesh: mesh, camera: camera, width: 31, height: 31, style: style)
        // Let the tile show through outside the silhouette.
        let background = Array(bitmap.pixels.prefix(3))
        for i in stride(from: 0, to: bitmap.pixels.count, by: 4) {
            if bitmap.pixels[i..<(i + 3)].elementsEqual(background) { bitmap.pixels[i + 3] = 0 }
        }
        let preview = PreviewImage(
            image: ImageFormats.Image<ImageFormats.RGBA>(width: 31, height: 31, bytes: bitmap.pixels),
            pixelWidth: 31, pixelHeight: 31)
        if images.count >= 256, let first = images.keys.first { images.removeValue(forKey: first) }
        images[key] = preview
        return preview
    }
}
