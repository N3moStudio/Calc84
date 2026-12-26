import Foundation

/// Portrait Basic uses the width of the phone. Keep the shape close to
/// circular and reserve the toolbar and both readout lines on short screens.
public struct BasicKeypadLayout {
    public let keyWidth: CGFloat
    public let keyHeight: CGFloat
    public let gap: CGFloat
    public let bottomInset: CGFloat
    public var width: CGFloat { keyWidth * 4 + gap * 3 }
    public var height: CGFloat { keyHeight * 5 + gap * 4 }
    public var resultSize: CGFloat { max(44, min(72, keyHeight * 0.8)) }

    public init(available: CGSize) {
        gap = available.width < 360 ? 6 : 8
        bottomInset = min(28, max(8, (available.height - 570) * 0.14))
        let availableRow = floor((available.height - 180 - bottomInset - 4 * gap) / 5)
        let availableColumn = (available.width - 32 - 3 * gap) / 4
        keyWidth = max(44, min(96, availableColumn, availableRow * 16 / 15))
        keyHeight = max(44, min(availableRow, (keyWidth * 15 / 16).rounded()))
    }
}
