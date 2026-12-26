import XCTest
import CalcCore

final class CalculatorPrivacyTests: XCTestCase {
    func testPairsConsumeOnceAndCancelOnOtherInput() {
        var pair = EqualsPair()
        XCTAssertFalse(pair.tap(at: 1))
        XCTAssertTrue(pair.tap(at: 1.32))
        XCTAssertFalse(pair.tap(at: 1.42))
        XCTAssertFalse(pair.tap(at: 1.52))
        XCTAssertFalse(pair.tap(at: 2))
        pair.cancel()
        XCTAssertFalse(pair.tap(at: 2.1))
        XCTAssertFalse(pair.tap(at: 2.44))
        XCTAssertTrue(pair.tap(at: 2.54))
    }

    func testPrivateInputNeverBecomesEligibleMath() {
        for value in ["", "7", "123456", "-125", "9.1", "0.0003", "(123456)"] {
            XCTAssertFalse(CompletedMath.isOperation(value))
            XCTAssertFalse(CompletedMath.eligible(value, answer: "1"))
        }
        for value in ["1+", "123456+1", "12×345678", "sin(1)", "a+2", "1 + 2"] {
            XCTAssertFalse(CompletedMath.eligible(value, answer: "1"))
        }
        XCTAssertFalse(CompletedMath.eligible("12345×11", answer: "135795"))
        XCTAssertTrue(CompletedMath.eligible("128+36", answer: "164"))
        XCTAssertTrue(CompletedMath.eligible("1−3", answer: "-2"))
    }
}
