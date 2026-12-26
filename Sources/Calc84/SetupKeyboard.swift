#if os(iOS)
import SwiftUI

enum SetupInputField: Hashable {
    case recoveryConfirmation, sourceRecovery, calculatorCode, codeConfirmation
}

/// Every setup input shares one focus owner, including the recovery-key section.
struct SetupKeyboard: ViewModifier {
    var focus: FocusState<SetupInputField?>.Binding
    private func finishEditing() {
        focus.wrappedValue = nil
        // A secure text field can still own the responder during a Form update.
        // Target only the current responder, never an unrelated window.
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                        to: nil, from: nil, for: nil)
    }

    func body(content: Content) -> some View {
        content
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                // A navigation button stays reachable even when a number pad
                // has no Return key or the host omits a keyboard accessory.
                ToolbarItem(placement: .topBarTrailing) {
                    if focus.wrappedValue != nil {
                        Button("Done", action: finishEditing)
                            .accessibilityIdentifier("setup.dismissKeyboard")
                    }
                }
            }
            .onSubmit { finishEditing() }
            .onAppear { focus.wrappedValue = nil }
            .onDisappear { focus.wrappedValue = nil }
    }
}
#endif
