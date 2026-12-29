#if os(iOS)
import SwiftUI
import UIKit
import CalcCore

@main
struct Calc84App: App {
    init() { AppPreferences.register() }
    @UIApplicationDelegateAdaptor(PrivacyDelegate.self) private var delegate
    @StateObject private var vault = VaultModel()
    @StateObject private var sharedBackup = SharedBackupModel()
    @StateObject private var sharedFiles = SharedFilesModel()
    var body: some Scene {
        WindowGroup {
            CalculatorView().environmentObject(vault).environmentObject(vault.cloud)
                .environmentObject(sharedBackup).environmentObject(sharedFiles)
                .modifier(AppearanceRoot())
        }
    }
}

/// A separate window also covers sheets and document previews in app-switcher snapshots.
@MainActor
final class PrivacyDelegate: NSObject, UIApplicationDelegate {
    private var shields: [UIWindow] = []
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        TemporaryFiles.clean()
        CameraInbox.removeAbandonedWorkingCopies()
        for name in [UIScene.willDeactivateNotification, UIApplication.willResignActiveNotification,
                     UIApplication.protectedDataWillBecomeUnavailableNotification,
                     UIScene.didEnterBackgroundNotification, UIApplication.didEnterBackgroundNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(cover), name: name, object: nil)
        }
        for name in [UIScene.didActivateNotification, UIApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(uncover), name: name, object: nil)
        }
        return true
    }
    @objc private func cover() {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            guard !shields.contains(where: { $0.windowScene === scene }) else { continue }
            let window = UIWindow(windowScene: scene)
            window.windowLevel = .alert + 10
            let controller = UIViewController()
            let theme = Calc84Palette.theme
            controller.view.backgroundColor = Calc84Palette.ui(.canvas, theme: theme)
            let label = UILabel()
            label.text = "0"
            label.font = .monospacedDigitSystemFont(ofSize: 56, weight: .regular)
            label.textColor = Calc84Palette.ui(.text, theme: theme)
            label.translatesAutoresizingMaskIntoConstraints = false
            controller.view.addSubview(label)
            NSLayoutConstraint.activate([
                label.trailingAnchor.constraint(equalTo: controller.view.safeAreaLayoutGuide.trailingAnchor, constant: -32),
                label.topAnchor.constraint(equalTo: controller.view.safeAreaLayoutGuide.topAnchor, constant: 100)
            ])
            window.rootViewController = controller
            window.isHidden = false
            shields.append(window)
        }
    }
    @objc private func uncover() {
        // Keep the shield over the dismissal transaction on a quick switch back.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.shields.removeAll { window in
                guard window.windowScene == nil || window.windowScene?.activationState == .foregroundActive else {
                    return false
                }
                window.isHidden = true
                return true
            }
        }
    }
}
#endif
