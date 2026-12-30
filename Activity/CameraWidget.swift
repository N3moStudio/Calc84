import AppIntents
import SwiftUI
import WidgetKit

extension CameraIcon: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Camera Icon" }
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] {
        [.system: "System", .classic: "Classic", .outline: "Outline", .dot: "Dot",
         .bold: "Bold", .box: "Box", .compact: "Compact", .action: "Action",
         .retro: "Retro", .instant: "Instant", .aperture: "Aperture", .sparkle: "Sparkle",
         .ai: "AI", .video: "Video", .reels: "Reels", .movie: "Movie"]
    }
}

struct CameraWidgetSettings: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "Camera" }
    @Parameter(title: "Icon", default: .system) var icon: CameraIcon
}

struct CameraEntry: TimelineEntry {
    let date = Date()
    let icon: CameraIcon
}

struct CameraProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> CameraEntry { CameraEntry(icon: .system) }
    func snapshot(for configuration: CameraWidgetSettings, in context: Context) async -> CameraEntry {
        CameraEntry(icon: configuration.icon)
    }
    func timeline(for configuration: CameraWidgetSettings, in context: Context) async -> Timeline<CameraEntry> {
        Timeline(entries: [CameraEntry(icon: configuration.icon)], policy: .never)
    }
}

struct CameraWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: CameraShortcut.widgetKind, intent: CameraWidgetSettings.self,
                               provider: CameraProvider()) { entry in
            Button(intent: OpenCameraIntent()) {
                ZStack {
                    AccessoryWidgetBackground()
                    CameraGlyph(icon: entry.icon).padding(8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open Camera")
            .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Camera")
        .description("Open the camera for a photo or video.")
        .supportedFamilies([.accessoryCircular])
        .contentMarginsDisabled()
    }
}

@available(iOSApplicationExtension 18.0, *)
struct CameraControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: CameraShortcut.controlKind) {
            ControlWidgetButton(action: OpenCameraIntent()) {
                Label("Camera", systemImage: "camera.fill")
            }
        }
        .displayName("Camera")
        .description("Open the camera for a photo or video.")
    }
}
