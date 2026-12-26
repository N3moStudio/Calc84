import Foundation

public enum CalculationError: Error, LocalizedError {
    case invalidExpression, nonFinite
    public var errorDescription: String? {
        switch self {
        case .invalidExpression: return "Check the expression."
        case .nonFinite: return "Result is undefined."
        }
    }
}

/// A bounded recursive-descent parser. Never evaluates scripts or arbitrary code.
public struct Calculator {
    private static func splitOperand(_ expression: String) -> (String, String) {
        let characters = Array(expression)
        var depth = 0
        var start = 0
        for index in characters.indices.reversed() {
            let character = characters[index]
            if character == ")" { depth += 1; continue }
            if character == "(" {
                if depth > 0 { depth -= 1; continue }
                start = index + 1; break
            }
            guard depth == 0, "+−-×÷*/^,".contains(character) else { continue }
            // Signs following an operator or an opening parenthesis are unary;
            // signs immediately after a numeric exponent belong to the number.
            if character == "+" || character == "-" || character == "−" {
                if index == 0 || "+−-×÷*/^(,".contains(characters[index - 1]) { continue }
                if (characters[index - 1] == "e" || characters[index - 1] == "E"),
                   index >= 2, characters[index - 2].isNumber || characters[index - 2] == "." { continue }
            }
            start = index + 1; break
        }
        return (String(characters[..<start]), String(characters[start...]))
    }

    /// Toggle the last operand without changing the preceding calculation.
    public static func toggleSign(_ expression: String) -> String {
        let (prefix, operand) = splitOperand(expression)
        guard !operand.isEmpty else { return expression }
        if operand.hasPrefix("-("), operand.hasSuffix(")") {
            return prefix + String(operand.dropFirst(2).dropLast())
        }
        return prefix + "-(" + operand + ")"
    }

    /// Accept either sin → 30 or 30 → sin. Never rewrite earlier terms.
    public static func applying(_ key: String, to expression: String) -> String {
        let (prefix, operand) = splitOperand(expression)
        let hasValue = !operand.isEmpty
        let value = hasValue ? operand : "0"
        switch key {
        case "square", "cube", "factorial":
            let suffix = key == "square" ? "²" : key == "cube" ? "³" : "!"
            let needsGroup = value.first.map { "+-−".contains($0) } ?? false
            return prefix + (needsGroup ? "(" + value + ")" : value) + suffix
        case "reciprocal":
            // Keep the reciprocal together after division or power, and for the next function.
            return prefix + "(1÷(" + (hasValue ? value + "))" : "")
        case "exp", "ten", "two":
            let base = key == "exp" ? "e" : key == "ten" ? "10" : "2"
            return prefix + base + "^(" + (hasValue ? value + ")" : "")
        case "root", "logbase", "reversepower":
            return prefix + key + "(" + value + ","
        case "sin", "cos", "tan", "asin", "acos", "atan", "sinh", "cosh", "tanh",
             "asinh", "acosh", "atanh", "sqrt", "cbrt", "ln", "log", "binarylog":
            return prefix + key + "(" + (hasValue ? operand + ")" : "")
        default: return expression
        }
    }

    /// Equals closes any still open function arguments. The parser stays strict.
    public static func closingGroups(_ expression: String) -> String {
        var depth = 0
        for c in expression {
            if c == "(" { depth += 1 }
            if c == ")" { depth -= 1 }
            if depth < 0 { return expression }
        }
        guard expression.count + depth <= 256 else { return expression }
        return expression + String(repeating: ")", count: depth)
    }

    /// Ordinary keypad buttons insert one character. Keep headroom for closing groups.
    public static func canInsertKey(in expression: String, replacing selection: NSRange, evaluated: Bool) -> Bool {
        // After Equals the next key starts fresh or appends to the short displayed answer.
        if evaluated || expression.count < 248 { return true }
        return selection.length > 0 && Range(selection, in: expression) != nil
    }

    public static func clearEntry(_ expression: String) -> String {
        splitOperand(expression).0
    }

    public static func evaluate(_ expression: String, degrees: Bool = true) throws -> Double {
        guard expression.count <= 256 else { throw CalculationError.invalidExpression }
        var parser = Parser(text: expression, degrees: degrees)
        let value = try parser.sum()
        guard parser.index == parser.characters.count else { throw CalculationError.invalidExpression }
        guard value.isFinite else { throw CalculationError.nonFinite }
        return value == 0 ? 0 : value
    }

    public static func display(_ value: Double) -> String {
        String(format: "%.12g", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    private struct Parser {
        var characters: [Character]
        var index = 0
        let degrees: Bool
        init(text: String, degrees: Bool) {
            characters = Array(text.replacingOccurrences(of: "×", with: "*")
                .replacingOccurrences(of: "÷", with: "/")
                .replacingOccurrences(of: "−", with: "-")
                .filter { !$0.isWhitespace })
            self.degrees = degrees
        }
        mutating func take(_ c: Character) -> Bool {
            guard index < characters.count, characters[index] == c else { return false }
            index += 1
            return true
        }
        mutating func sum() throws -> Double {
            var value = try product()
            while index < characters.count {
                if take("+") { value += try product() }
                else if take("-") { value -= try product() }
                else { break }
            }
            return value
        }
        mutating func product() throws -> Double {
            var value = try unary()
            while index < characters.count {
                if take("*") { value *= try unary() }
                else if take("/") { value /= try unary() }
                else { break }
            }
            return value
        }
        mutating func unary() throws -> Double {
            if take("+") { return try unary() }
            if take("-") { return -(try unary()) }
            return try power()
        }
        mutating func power() throws -> Double {
            var value = try primary()
            // A later operation can hide an invalid operand, e.g. 1/(1/0)
            // or sqrt(-1)^0. Reject it before another operation consumes it.
            guard value.isFinite else { throw CalculationError.nonFinite }
            while index < characters.count {
                if take("%") { value /= 100 }
                else if take("²") { value *= value }
                else if take("³") { value = value * value * value }
                else if take("!") {
                    guard (0...170).contains(value), value.rounded() == value else { throw CalculationError.nonFinite }
                    value = (1..<(Int(value) + 1)).reduce(1.0) { $0 * Double($1) }
                } else { break }
                guard value.isFinite else { throw CalculationError.nonFinite }
            }
            if take("^") {
                value = pow(value, try unary())
                guard value.isFinite else { throw CalculationError.nonFinite }
            }
            return value
        }
        mutating func primary() throws -> Double {
            if take("(") {
                let value = try sum()
                guard take(")") else { throw CalculationError.invalidExpression }
                return value
            }
            if take("π") { return .pi }
            guard index < characters.count else { throw CalculationError.invalidExpression }
            if characters[index].isLetter {
                let start = index
                while index < characters.count, characters[index].isLetter { index += 1 }
                let name = String(characters[start..<index])
                if name == "e" { return M_E }
                guard take("(") else { throw CalculationError.invalidExpression }
                let value = try sum()
                guard value.isFinite else { throw CalculationError.nonFinite }
                if ["root", "logbase", "reversepower"].contains(name) {
                    guard take(",") else { throw CalculationError.invalidExpression }
                    let y = try sum()
                    guard take(")") else { throw CalculationError.invalidExpression }
                    guard y.isFinite else { throw CalculationError.nonFinite }
                    switch name {
                    case "logbase":
                        guard y > 0, y != 1 else { throw CalculationError.nonFinite }
                        return log(value) / log(y)
                    case "root":
                        guard y != 0 else { throw CalculationError.nonFinite }
                        if value < 0, abs(y.truncatingRemainder(dividingBy: 2)) == 1 {
                            return -pow(-value, 1 / y)
                        }
                        return pow(value, 1 / y)
                    default: return pow(y, value)
                    }
                }
                guard take(")") else { throw CalculationError.invalidExpression }
                let angle = degrees ? value * .pi / 180 : value
                switch name {
                case "sin": return sin(angle)
                case "cos": return cos(angle)
                case "tan": return abs(cos(angle)) < 1e-14 ? .nan : tan(angle)
                case "asin": return asin(value) * (degrees ? 180 / .pi : 1)
                case "acos": return acos(value) * (degrees ? 180 / .pi : 1)
                case "atan": return atan(value) * (degrees ? 180 / .pi : 1)
                case "sinh": return sinh(value)
                case "cosh": return cosh(value)
                case "tanh": return tanh(value)
                case "asinh": return asinh(value)
                case "acosh": return acosh(value)
                case "atanh": return atanh(value)
                case "binarylog": return log2(value)
                case "cbrt": return cbrt(value)
                case "sqrt": return sqrt(value)
                case "ln": return log(value)
                case "log": return log10(value)
                case "abs": return abs(value)
                default: throw CalculationError.invalidExpression
                }
            }
            let start = index
            while index < characters.count, "0123456789".contains(characters[index]) || characters[index] == "." { index += 1 }
            if index < characters.count, characters[index] == "e" || characters[index] == "E" {
                index += 1
                if index < characters.count, characters[index] == "+" || characters[index] == "-" { index += 1 }
                while index < characters.count, "0123456789".contains(characters[index]) { index += 1 }
            }
            guard index > start, let number = Double(String(characters[start..<index])) else {
                throw CalculationError.invalidExpression
            }
            return number
        }
    }
}
