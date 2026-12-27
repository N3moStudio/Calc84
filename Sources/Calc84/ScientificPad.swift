#if os(iOS)
import SwiftUI

/// The same five rows sit above the basic grid in portrait and beside it in landscape.
struct ScientificPad: View {
    let width: CGFloat
    let height: CGFloat
    let spacing: CGFloat
    let degrees: Bool
    let second: Bool
    let hasMemory: Bool
    let ink: Color
    let fill: Color
    let menuOpen: Bool
    let action: (String) -> Void
    @Environment(\.colorSchemeContrast) private var contrast

    private var rows: [[String]] {
        [
            ["(", ")", "mc", "m+", "m−", "mr"],
            ["2nd", "square", "cube", "^", second ? "reversepower" : "exp", second ? "two" : "ten"],
            ["reciprocal", "sqrt", "cbrt", "root", second ? "logbase" : "ln", second ? "binarylog" : "log"],
            ["factorial", second ? "asin" : "sin", second ? "acos" : "cos", second ? "atan" : "tan", "e", "EE"],
            ["Rand", second ? "asinh" : "sinh", second ? "acosh" : "cosh", second ? "atanh" : "tanh",
             "π", degrees ? "DEG" : "RAD"]
        ]
    }

    private static let glyphs = [
        "square": "x²", "cube": "x³", "^": "xʸ", "reversepower": "yˣ", "exp": "eˣ", "ten": "10ˣ",
        "two": "2ˣ", "reciprocal": "¹⁄ₓ", "sqrt": "²√x", "cbrt": "³√x", "root": "ʸ√x",
        "logbase": "logᵧ", "log": "log₁₀", "binarylog": "log₂", "factorial": "x!",
        "DEG": "Rad", "RAD": "Deg", "asin": "sin⁻¹", "acos": "cos⁻¹", "atan": "tan⁻¹",
        "asinh": "sinh⁻¹", "acosh": "cosh⁻¹", "atanh": "tanh⁻¹"
    ]
    private static let spoken = [
        "(": "Open parenthesis", ")": "Close parenthesis", "mc": "Clear memory", "m+": "Memory add",
        "m−": "Memory subtract", "mr": "Recall memory", "2nd": "Second functions", "square": "Square",
        "cube": "Cube", "^": "Power", "exp": "e to the power of x", "ten": "Ten to the power of x",
        "two": "Two to the power of x", "reversepower": "y to the power of x", "reciprocal": "Reciprocal",
        "sqrt": "Square root", "cbrt": "Cube root", "root": "Nth root", "logbase": "Logarithm with base",
        "ln": "Natural logarithm", "log": "Base ten logarithm", "binarylog": "Base two logarithm",
        "factorial": "Factorial", "sin": "Sine", "cos": "Cosine", "tan": "Tangent", "asin": "Inverse sine",
        "acos": "Inverse cosine", "atan": "Inverse tangent", "sinh": "Hyperbolic sine", "cosh": "Hyperbolic cosine",
        "tanh": "Hyperbolic tangent", "asinh": "Inverse hyperbolic sine", "acosh": "Inverse hyperbolic cosine",
        "atanh": "Inverse hyperbolic tangent", "Rand": "Random number", "EE": "Enter exponent", "π": "Pi",
        "DEG": "Switch to radians", "RAD": "Switch to degrees"
    ]

    var body: some View {
        let side = (width - 5 * spacing) / 6
        VStack(spacing: spacing) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: spacing) {
                    ForEach(row, id: \.self) { value in
                        scientificButton(value, side: side)
                    }
                }
            }
        }.buttonStyle(CalcKeyStyle())
    }

    private func scientificButton(_ value: String, side: CGFloat) -> some View {
        let selected = (value == "2nd" && second) || (value == "mr" && hasMemory)
        let size = min(21, height * 0.35, side * 0.34)
        return Button { action(value) } label: {
            Group {
                if value == "2nd" {
                    HStack(spacing: 0) {
                        Text("2")
                        Text("nd").font(.system(size: size * 0.65)).baselineOffset(size * 0.45)
                    }
                } else {
                    Text(verbatim: Self.glyphs[value] ?? value)
                }
            }
            .font(.system(size: size, weight: contrast == .increased ? .medium : .regular, design: .rounded))
            .lineLimit(1).minimumScaleFactor(0.72)
            .padding(.horizontal, 3)
            .frame(width: side, height: height)
            .foregroundStyle(selected ? fill : ink)
            .background(selected ? ink : fill, in: Capsule())
            .overlay(Capsule().strokeBorder(ink.opacity(contrast == .increased ? 0.46 : 0.14), lineWidth: 0.8))
        }
        .accessibilityIdentifier(value)
        .accessibilityLabel(Self.spoken[value] ?? value)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHidden(menuOpen)
    }
}
#endif
