#if os(iOS)
import SwiftUI

/// The widget stores its own selection in its configuration. The public
/// calculator button uses a local preference and keeps its original default.
enum CameraIcon: String, CaseIterable, Identifiable {
    case system = "System"
    case classic = "Classic", outline = "Outline", dot = "Dot", bold = "Bold"
    case box = "Box", compact = "Compact", action = "Action", retro = "Retro"
    case instant = "Instant", aperture = "Aperture", sparkle = "Sparkle", ai = "AI"
    case video = "Video", reels = "Reels", movie = "Movie"

    static let preference = "calculator.cameraIcon"
    var id: String { rawValue }
    var asset: String? { self == .system ? nil : "Camera" + rawValue }
}

struct CameraGlyph: View {
    let icon: CameraIcon
    var body: some View {
        Group {
            if let asset = icon.asset {
                Image(asset, bundle: .main).resizable().renderingMode(.template)
            } else {
                Image(systemName: "camera").resizable().scaledToFit()
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
#endif
