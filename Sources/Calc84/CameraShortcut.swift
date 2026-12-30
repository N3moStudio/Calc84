#if os(iOS)
import AppIntents
import SwiftUI

/// Shared with the widget. The only external destination is the foreground
/// camera. No file URL, library identity or capture command crosses processes.
enum CameraDestination: String, AppEnum {
    case camera
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Camera" }
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] { [.camera: "Camera"] }
}

struct OpenCameraIntent: OpenIntent {
    static var title: LocalizedStringResource { "Open Camera" }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }
    static var isDiscoverable: Bool { false }
    @Parameter(title: "Destination") var target: CameraDestination

    init() { target = .camera }

    @MainActor
    func perform() async throws -> some IntentResult {
        CameraShortcut.shared.request()
        return .result()
    }
}

/// An intent may run before the root view appears. Only keep a one-shot signal
/// in the foreground process. Never restore it after a force quit.
@MainActor
final class CameraShortcut: ObservableObject {
    static let shared = CameraShortcut()
    nonisolated static let widgetKind = "studio.n3mo.calc84.camera"
    nonisolated static let controlKind = "studio.n3mo.calc84.camera.control"
    @Published private(set) var pending = false

    func request() {
        if !pending { pending = true }
    }

    @discardableResult
    func consume() -> Bool {
        guard pending else { return false }
        pending = false
        return true
    }
}

/// Presentation must wait for a real sheet dismissal and an active scene.
/// In particular, opening a widget can never resume an old private screen.
enum CameraArrival {
    case idle, waitingForDismissal, ready

    mutating func prepare(dismissing: Bool) {
        self = dismissing ? .waitingForDismissal : .ready
    }

    mutating func didDismiss() {
        if self == .waitingForDismissal { self = .ready }
    }

    mutating func take(active: Bool, protectedDataAvailable: Bool) -> Bool {
        guard self == .ready, active, protectedDataAvailable else { return false }
        self = .idle
        return true
    }
}
#endif
