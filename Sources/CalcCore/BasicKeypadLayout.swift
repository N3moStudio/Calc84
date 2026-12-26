import Foundation

/// Portrait S3. Reserve space for the toolbar and two-line readout before scaling.
public struct BasicKeypadLayout {
    public let diameter: CGFloat
    public let gap: CGFloat
    public var width: CGFloat { diameter * 4 + gap * 3 }
    public var height: CGFloat { diameter * 5 + gap * 4 }

    public init(available: CGSize) {
        let scale = min(1, available.width / 402, (available.height - 180) / 384)
        gap = max(4, floor(16 * scale))
        diameter = max(44, floor(64 * scale))
    }
}
