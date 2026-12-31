#if os(iOS)
import SwiftUI

struct CameraZoomControls: View {
    @ObservedObject var readout: QuickCamera.ZoomReadout
    let silent: Bool
    let set: (CGFloat, Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var solid
    @GestureState private var slide: CGFloat? = nil

    var body: some View {
        HStack(spacing: 8) {
            if let zoom = readout.state, zoom.adjustable {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) {
                        ForEach(zoom.stops, id: \.self) { stop in
                            choice(stop, zoom: zoom)
                        }
                    }.fixedSize()
                    // Narrow split views retain an adjustable dial.
                    choice(zoom.stops.first ?? 1, zoom: zoom, compact: true)
                }
                .padding(3)
                .background(.black.opacity(solid ? 1 : 0.68), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.18)))
                .opacity(slide == nil ? 1 : 0.02)
                .onChange(of: slide) { previous, current in
                    guard let current, let state = readout.state else { return }
                    set(state.scrolling(by: current - (previous ?? 0)).value, false)
                }
            }
            if silent {
                Image(systemName: "mic.slash.fill")
                    .frame(width: 44, height: 44)
                    .background(.black.opacity(solid ? 1 : 0.72), in: Circle())
                    .accessibilityLabel("No audio")
            }
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) {
            if slide != nil, let zoom = readout.state {
                CameraZoomDial(zoom: zoom, solid: solid)
                    .frame(maxWidth: 340).frame(height: 102)
                    .padding(.horizontal, silent ? 45 : 0)
                    .allowsHitTesting(false).accessibilityHidden(true)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.92, anchor: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.16), value: slide != nil)
    }

    private func choice(_ stop: CGFloat, zoom: CameraZoom, compact: Bool = false) -> some View {
        let selected = compact || zoom.selected == stop
        let label = number(selected ? zoom.value : stop) + (selected ? "×" : "")
        let hold = LongPressGesture(minimumDuration: 0.18, maximumDistance: 24)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
        return Text(verbatim: label)
            .font(.callout.weight(.semibold).monospacedDigit())
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .lineLimit(1).minimumScaleFactor(0.55)
            .foregroundStyle(selected ? Color.black : .white)
            .frame(width: 42, height: 42)
            .background(selected ? Color.white : .clear, in: Circle())
            .frame(width: 46, height: 44)
            .contentShape(Rectangle())
            // Keep the touched control in the hierarchy while the dial
            // overlays it. A long press must never also select a preset.
            .gesture(hold.exclusively(before: TapGesture())
                .updating($slide) { event, offset, _ in
                    if case .first(.second(true, let drag)) = event {
                        offset = drag?.translation.width ?? 0
                    }
                }
                .onEnded { event in
                    if case .second = event { set(compact ? 1 : stop, !reduceMotion) }
                })
            .accessibilityElement()
            .accessibilityIdentifier("camera.zoom." + String(Double(stop)))
            .accessibilityLabel(compact ? "Camera zoom" : "Zoom to " + number(stop) + " times")
            .accessibilityValue(number(zoom.value) + " times")
            .accessibilityHint("Adjust up or down for finer zoom.")
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { set(compact ? 1 : stop, !reduceMotion) }
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: set(zoom.value + 0.1, false)
                case .decrement: set(zoom.value - 0.1, false)
                @unknown default: break
                }
            }
    }
}

private func number(_ value: CGFloat) -> String {
    Double(value).formatted(.number.precision(.fractionLength(0...1)))
}

/// Tick spacing, labels and finger travel share the same logarithmic scale.
private struct CameraZoomDial: View {
    let zoom: CameraZoom
    let solid: Bool

    var body: some View {
        ZStack(alignment: .bottom) {
            Canvas { context, size in
                let middle = size.width / 2
                let radius = max(size.width * 0.8, 128)
                let scale = CameraZoom.pointsPerDoubling
                func point(_ x: CGFloat, inset: CGFloat) -> CGPoint {
                    let angle = x / radius
                    return CGPoint(x: middle + sin(angle) * (radius - inset),
                                   y: radius + 5 - cos(angle) * (radius - inset))
                }
                let disk = CGRect(x: middle - radius, y: 0, width: radius * 2, height: radius * 2)
                context.fill(Path(ellipseIn: disk), with: .color(.black.opacity(solid ? 1 : 0.85)))
                let step = scale / 12
                let position = log2(zoom.value) * scale
                let first = Int(floor(position / step))
                for i in (first - 32)...(first + 32) {
                    let x = CGFloat(i) * step - position
                    guard abs(x) < middle, zoom.range.contains(exp2(CGFloat(i) / 12)) else { continue }
                    let major = i.isMultiple(of: 12)
                    var tick = Path()
                    tick.move(to: point(x, inset: 3))
                    tick.addLine(to: point(x, inset: major ? 21 : 13))
                    context.stroke(tick, with: .color(.white.opacity(major ? 1 : 0.6)), lineWidth: major ? 2 : 1)
                }
                var lastX = -CGFloat.infinity
                for stop in zoom.stops {
                    let x = log2(stop) * scale - position
                    let place = point(x, inset: 36)
                    guard abs(x) < middle - 4, place.x > lastX + 28 else { continue }
                    let title = Text(verbatim: number(stop)).font(.caption.weight(.semibold)).foregroundColor(.white)
                    context.draw(title, at: place)
                    lastX = place.x
                }
                context.fill(Path(CGRect(x: middle - 1.5, y: 0, width: 3, height: 28)), with: .color(.white))
            }
            Text(verbatim: number(zoom.value) + "×")
                .font(.title3.weight(.semibold).monospacedDigit())
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .padding(.bottom, 7)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22))
    }
}
#endif
