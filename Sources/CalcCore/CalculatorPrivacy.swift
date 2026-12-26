import Foundation

/// Input timestamps are monotonic uptime in seconds. Never store a pair across launches.
public struct EqualsPair {
    public static let interval: TimeInterval = 0.33
    private var first: TimeInterval?
    private var lastPair: TimeInterval?
    public init() {}
    public mutating func cancel() { first = nil }
    public mutating func tap(at time: TimeInterval) -> Bool {
        if let lastPair, time - lastPair <= Self.interval { return false }
        if let first, time >= first, time - first <= Self.interval {
            self.first = nil
            lastPair = time
            return true
        }
        first = time
        return false
    }
}

public enum CalculatorReadoutPrivacy {
    /// Unary signs and even unfinished groups leave a single number private.
    /// Only the readout strips these wrappers. A hold must check the raw entry.
    public static func concealsEntry(_ expression: String) -> Bool {
        let operand = expression.drop(while: { "(+−-".contains($0) })
        let digits = operand.prefix(while: { $0.isNumber })
        guard VaultCode.isDirectEntry(String(digits), evaluated: false) else { return false }
        // Editing can put a point outside a sign group or leave a second
        // point after a zero fraction. Protect these even on a parse error.
        // Only a sign directly after E belongs to a numeric suffix.
        var afterExponent = false
        for symbol in operand[digits.endIndex...] {
            switch symbol {
            case ")", ".", "0": break
            case "E", "e": afterExponent = true; continue
            case "+", "−", "-": guard afterExponent else { return false }
            default: return false
            }
            afterExponent = false
        }
        return true
    }
}

/// Only evaluated operations can leave the readout. The activity admits a narrower
/// subset than private, session-only history, including no code-length digit runs.
public enum CompletedMath {
    public static func isOperation(_ expression: String) -> Bool {
        // Only classify successfully evaluated expressions. A sign can belong
        // to a grouped number or its exponent, e.g. (-42) or 1E-3.
        var previous: Character?
        var beforePrevious: Character?
        for symbol in expression where !symbol.isWhitespace {
            if "×÷*/^!%²³".contains(symbol) { return true }
            if symbol == "(", previous?.isLetter == true { return true }
            if "+−-".contains(symbol), let previous {
                if previous.isNumber || ".)π".contains(previous) { return true }
                if previous == "e", beforePrevious?.isNumber != true, beforePrevious != "." { return true }
            }
            beforePrevious = previous
            previous = symbol
        }
        return false
    }

    public static func eligible(_ expression: String, answer: String) -> Bool {
        guard isOperation(expression), !answer.isEmpty, expression.count + answer.count <= 44,
              let computed = try? Calculator.evaluate(expression), Calculator.display(computed) == answer,
              expression.allSatisfy({ "0123456789.+−-×÷()^%".contains($0) }),
              answer.allSatisfy({ "0123456789.+−-eE".contains($0) }) else { return false }
        return [expression, answer].allSatisfy {
            !$0.split(whereSeparator: { !$0.isNumber }).contains { $0.count >= 6 }
        }
    }
}
