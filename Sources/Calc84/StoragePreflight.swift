#if os(iOS)
import Foundation
import SwiftUI
import CalcCore

enum StoragePreflight {
    static func available() throws -> Int64? {
        try URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
    }
    static func require(bytes: Int64) throws {
        // Application Support may not exist on an empty installation. The app's
        // home already exists on the same volume, including in LiveContainer.
        try require(bytes: bytes, available: available())
    }
    static func require(bytes: Int64, available: Int64?) throws {
        guard let available else { return }
        let needed = StorageBudget.required(sourceBytes: bytes, copies: 1)
        guard available >= needed else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError,
                userInfo: [NSLocalizedDescriptionKey: "Free up at least " + ByteCountFormatter.string(fromByteCount: needed - available, countStyle: .file) + " on this phone, then try again. Your existing files are unchanged."])
        }
    }
}

struct StorageEstimateView: View {
    let bytes: Int64
    var copies: Int64 = 3
    var showEstimate = true
    var checkedCapacity: Int64? = nil
    @State private var available: Int64?
    private var needed: Int64 { StorageBudget.required(sourceBytes: bytes, copies: copies) }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showEstimate {
                Label("About " + ByteCountFormatter.string(fromByteCount: needed, countStyle: .file) + " temporary space needed", systemImage: "internaldrive")
            }
            if let capacity = checkedCapacity ?? available, capacity < needed {
                Text("Free up at least " + ByteCountFormatter.string(fromByteCount: needed - max(0, capacity), countStyle: .file) + " before continuing.")
                    .fontWeight(.semibold)
            }
        }.font(.footnote).foregroundStyle(Calc84Palette.color(.muted))
            .task(id: needed) {
                if checkedCapacity == nil { available = try? StoragePreflight.available() }
            }
    }
}
#endif
