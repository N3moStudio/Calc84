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

/// Only evaluated operations can leave the readout. The activity admits a narrower
/// subset than private, session-only history, including no code-length digit runs.
public enum CompletedMath {
    public static func isOperation(_ expression: String) -> Bool {
        expression.dropFirst().contains(where: { "+−-×÷*/^!%".contains($0) })
            || (expression.contains("(") && expression.contains(where: { $0.isLetter }))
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
