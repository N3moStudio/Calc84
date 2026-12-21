import Foundation

/// Owned by the setup screen's identity, including its child navigation.
/// Explicit cancellation/lock destroys the screen; navigating back preserves the key.
public struct SetupSession: Sendable {
    public private(set) var recovery = VaultCode.generateRecovery()
    public var confirmation = ""
    public var saved = false
    public init() {}
    public var canCreate: Bool { recoveryConfirmationIssue == nil }
    public var recoveryConfirmationIssue: String? {
        let key = VaultCode.normalizeRecovery(recovery)
        guard VaultCode.validRecovery(key) else { return "Return to the calculator and reopen setup to generate a new recovery key." }
        guard saved else { return "Save your full recovery key somewhere safe, then turn on the saved-key switch." }
        guard !confirmation.isEmpty else { return "Enter the last 8 characters of your new recovery key." }
        guard confirmation.count == 8 else { return "Enter exactly 8 characters from the end of your new recovery key." }
        guard confirmation.uppercased() == String(key.suffix(8)) else { return "The recovery-key confirmation does not match. Check the last 8 characters." }
        return nil
    }
    public static func calculatorCodeIssue(_ code: String, confirmation: String) -> String? {
        guard !code.isEmpty else { return "Enter a new calculator code with 6-12 digits." }
        guard VaultCode.valid(code) else { return "Choose a personal code with 6-12 digits. The original shared code is retired." }
        guard !confirmation.isEmpty else { return "Enter your calculator code again in Confirm calculator code." }
        guard code == confirmation else { return "The calculator codes do not match yet." }
        return nil
    }
    public mutating func clear() { recovery = ""; confirmation = ""; saved = false }
}
