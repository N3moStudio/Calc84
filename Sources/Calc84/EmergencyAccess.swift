#if os(iOS)
import SwiftUI
import ActivityKit
import CalcCore

enum EmergencyAccess {
    static let enabledKey = "calculator.doubleEquals.enabled"
    static let blockedKey = "calculator.doubleEquals.blocked"
    static let shareKey = "calculator.doubleEquals.completedMath"
    static var blocked: Bool { UserDefaults.standard.bool(forKey: blockedKey) }
    static var enabled: Bool { blocked || UserDefaults.standard.bool(forKey: enabledKey) }
    static var share: Bool { enabled && UserDefaults.standard.bool(forKey: shareKey) }
}

struct EmergencyAccessSection: View {
    @AppStorage(EmergencyAccess.enabledKey) private var enabled = false
    @AppStorage(EmergencyAccess.shareKey) private var share = false
    var body: some View {
        Section {
            Toggle("Double Equals", isOn: $enabled)
                .accessibilityIdentifier("privacy.doubleEquals")
                .onChange(of: enabled) { _, value in
                    if !value { share = false; CalculatorActivity.shared.clear() }
                }
            if enabled {
                Toggle("Show completed math publicly", isOn: $share)
                    .accessibilityIdentifier("privacy.publicMath")
                    .onChange(of: share) { _, value in
                        if !value { CalculatorActivity.shared.clear() }
                    }
            }
        } header: {
            Text("Emergency access block")
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text("When Double Equals is on, two quick taps on = block access to your library, even after a restart. Pause, then tap = twice again to remove the block. You’ll still need your code.")
                Text("Repeating = during math can trigger the block. You can turn off Double Equals in Privacy & Access.")
                Text("A Live Activity can show Calc84 on the Lock Screen, Dynamic Island and paired displays. If you allow public math, others can see completed equations and answers.")
            }
            .font(.footnote)
        }
    }
}

/// ActivityKit reports public calculator state only. It never controls access.
@MainActor
final class CalculatorActivity {
    static let shared = CalculatorActivity()
    private typealias Current = Activity<CalculatorAttributes>
    private var last: CalculatorAttributes.ContentState.Calculation?
    private var updates: Task<Void, Never>?

    typealias Content = CalculatorAttributes.ContentState

    static func approved(_ record: CalculationRecord, sharing: Bool) -> Content.Calculation? {
        guard sharing, CompletedMath.eligible(record.expression, answer: record.result) else { return nil }
        let equation = record.expression.map { "+−×÷".contains($0) ? " \($0) " : String($0) }.joined()
        return .init(equation: equation, answer: record.result)
    }

    func completed(_ record: CalculationRecord) {
        guard let calculation = Self.approved(record, sharing: EmergencyAccess.share) else { return }
        last = calculation
        reconcile()
    }
    func clear() { last = nil; reconcile() }

    func reconcile(start: Bool = false) {
        // Order end/update requests so an older completion cannot restore revoked content.
        let preceding = updates
        updates = Task {
            await preceding?.value
            let blocked = EmergencyAccess.blocked
            let existing = Current.activities
            for activity in existing.dropFirst(blocked ? 1 : 0) {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            guard blocked, EmergencyAccess.blocked else { return }
            // Ending duplicates can suspend while permission is revoked or history is cleared.
            let state = CalculatorAttributes.ContentState(mark: HomeIconSelection.shared.selected.rawValue,
                calculation: EmergencyAccess.share ? last : nil)
            let content = ActivityContent(state: state, staleDate: nil)
            if let first = existing.first {
                await first.update(content)
            } else if start && ActivityAuthorizationInfo().areActivitiesEnabled {
                _ = try? Current.request(attributes: CalculatorAttributes(), content: content, pushType: nil)
            }
        }
    }
}
#endif
