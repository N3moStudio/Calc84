import Foundation

/// A viewing choice in an unlocked library. Never encode this with a photo,
/// a backup, a preference or the next library session.
public struct TemporaryPreviewAccess: Identifiable, Equatable, Sendable {
    public enum Mode: Sendable { case skipPrompts, showPreviews }

    public let id = UUID()
    public let mode: Mode
    public let endDate: Date?
    public let deadline: ContinuousClock.Instant?
    private let session: UUID
    private let covered: Set<UUID>

    public init?(mode: Mode, session: UUID, covered: Set<UUID>, until endDate: Date?,
                 now: Date = .now, instant: ContinuousClock.Instant = .now) {
        if let endDate {
            // Either clock can end access. Changing the wall clock backwards
            // must not extend a window that the user has already started.
            let seconds = endDate.timeIntervalSince(now)
            guard seconds > 0, seconds.isFinite, endDate <= Date.distantFuture else { return nil }
            deadline = instant.advanced(by: .seconds(seconds))
        } else {
            deadline = nil
        }
        self.session = session
        self.covered = covered
        self.mode = mode
        self.endDate = endDate
    }

    public func active(in generation: UUID, now: Date = .now, instant: ContinuousClock.Instant = .now) -> Bool {
        guard generation == session else { return false }
        guard let endDate, let deadline else { return true }
        return now < endDate && instant < deadline
    }

    /// A new hidden capture or newly imported snap needs its own consent.
    public func includes(_ item: UUID) -> Bool { covered.contains(item) }
}
