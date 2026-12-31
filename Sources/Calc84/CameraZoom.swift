import Foundation

/// The capture device measures from its widest lens. The controls measure
/// from the normal field of view, which can be a different physical camera.
struct CameraZoom: Equatable, Sendable {
    private let factors: ClosedRange<CGFloat>
    private let multiplier: CGFloat
    let stops: [CGFloat]
    private(set) var value: CGFloat

    var range: ClosedRange<CGFloat> { factors.lowerBound * multiplier ... factors.upperBound * multiplier }
    var deviceFactor: CGFloat { min(factors.upperBound, max(factors.lowerBound, value / multiplier)) }
    var adjustable: Bool { range.upperBound - range.lowerBound > 0.001 }
    var selected: CGFloat { stops.last { $0 <= value + 0.001 } ?? range.lowerBound }

    init?(minimum: CGFloat, maximum: CGFloat, recommended: ClosedRange<CGFloat>? = nil,
          multiplier: CGFloat? = nil, wideIndex: Int? = nil, switches: [CGFloat] = [],
          native: [CGFloat] = [], value: CGFloat = 1) {
        guard minimum.isFinite, maximum.isFinite, minimum >= 1, maximum >= minimum else { return nil }
        var bounds = minimum ... maximum
        if let recommended, recommended.overlaps(bounds) {
            bounds = recommended.clamped(to: bounds)
        }
        // Before iOS 18 the switch immediately preceding the wide camera
        // tells us its native field of view. A dual wide starts at ultrawide,
        // while a wide + telephoto pair already starts at the normal lens.
        var scale: CGFloat = 1
        if let multiplier, multiplier.isFinite, multiplier > 0 {
            scale = multiplier
        } else if let index = wideIndex, index > 0, index <= switches.count,
                  switches[index - 1].isFinite, switches[index - 1] >= 1 {
            scale = 1 / switches[index - 1]
        }
        let low = bounds.lowerBound * scale, high = bounds.upperBound * scale
        guard low.isFinite, high.isFinite, low > 0 else { return nil }
        factors = bounds
        self.multiplier = scale
        self.value = min(high, max(low, value.isFinite ? value : 1))
        var choices: [CGFloat] = [low]
        for factor in (switches + native + [1 / scale]).sorted() where bounds.contains(factor) {
            let level = factor * scale
            if let previous = choices.last, level - previous >= 0.05 { choices.append(level) }
        }
        // On a single lens provide a digital shortcut only within its range.
        if choices == [1], high >= 2 { choices.append(2) }
        stops = choices
    }

    func setting(_ proposed: CGFloat) -> Self {
        guard proposed.isFinite else { return self }
        var result = self
        result.value = min(range.upperBound, max(range.lowerBound, proposed))
        return result
    }

    func pinching(by scale: CGFloat) -> Self {
        guard scale.isFinite, scale > 0 else { return self }
        return setting(value * scale)
    }

    // A constant distance doubles the zoom at any magnification. Incremental
    // motion lets the user immediately reverse away from either limit.
    static let pointsPerDoubling: CGFloat = 72
    func scrolling(by points: CGFloat) -> Self {
        guard points.isFinite else { return self }
        return pinching(by: exp2(-points / Self.pointsPerDoubling))
    }
}
