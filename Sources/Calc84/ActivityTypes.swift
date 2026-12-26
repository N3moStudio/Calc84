#if os(iOS)
import ActivityKit

struct CalculatorAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        struct Calculation: Codable, Hashable {
            let equation: String
            let answer: String
        }

        static let emptyLine = "nooo come back and do sum mathhh"
        let mark: String
        let calculation: Calculation?
        var compact: String? {
            guard let answer = calculation?.answer, answer.count <= 5 else { return nil }
            return answer
        }
    }
}
#endif
