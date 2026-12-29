// Pangrupa — a photo's preview tile: the one place a thumbnail is drawn.
//
// The composer chip and the transcript bubble both show a photo as a small
// square of the picture itself, never as an icon. The bitmap comes from
// `AttachmentThumbnails` (decoded once, corners already rounded into the alpha
// channel, since the toolkit's image view draws a rectangle); an image the
// decoder cannot read falls back to the palette's attach glyph, so a webp the
// decoder rejects still shows as a photo rather than as nothing.

import PangrupaDesign
import SwiftCrossUI

struct PhotoTile: View {
    let model: AppModel
    /// The thumbnail's `data:` URL, or `nil` when the photo has no preview.
    var thumbURL: String?
    /// The drawn edge, in points.
    var points: Double = AttachmentThumbnails.bubblePoints

    var body: some View {
        if let thumbURL, let image = AttachmentThumbnails.shared.bubbleImage(thumbDataURL: thumbURL) {
            // Resizable so the 64 px tile lands on the chip's 32 pt or the
            // bubble's 44 pt: the tile is decoded at 2× and drawn at 1×.
            Image(image)
                .resizable()
                .frame(width: points, height: points)
        } else {
            Glyph(model: model, icon: .attach, points: points * 0.45, role: .muted)
                .frame(width: points, height: points)
        }
    }
}
