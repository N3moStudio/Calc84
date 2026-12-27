import CalcMath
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
        var text = expression
        let result = text.withUTF8 { bytes in
            calc84_evaluate(bytes.baseAddress, bytes.count, degrees ? 1 : 0)
        }
        switch result.status {
        case 0: return result.value
        case 2: throw CalculationError.nonFinite
        default: throw CalculationError.invalidExpression
        }
    }

    public static func display(_ value: Double) -> String {
        String(format: "%.12g", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}
