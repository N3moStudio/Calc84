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

    func testStandaloneReadoutHidesSignedAndUnfinishedGroupsWithoutGrantingAccess() {
        let number = "123456"
        XCTAssertTrue(CalculatorReadoutPrivacy.concealsEntry(number))
        for entry in [Calculator.toggleSign(number), "-(123456", "((123456)", "(+123456)",
                      "−123456", "+123456", "123456)", "(-000001234567)"] {
            XCTAssertTrue(CalculatorReadoutPrivacy.concealsEntry(entry), entry)
            XCTAssertFalse(VaultCode.isDirectEntry(entry, evaluated: false), entry)
        }
        for entry in ["", "-(", "12345", "-(12345)", "1234567890123", "128+36",
                      "193456789012+3", "(-123456)+1", "1−123456", "123456%", "sin(123456)"] {
            XCTAssertFalse(CalculatorReadoutPrivacy.concealsEntry(entry), entry)
        }
    }

    func testNeutralDecimalAndExponentKeepTheSameStandaloneDigitsPrivate() throws {
        for entry in ["123456.", "123456.00", "-(123456.)", "123456E0", "(123456.0E-00)", "+123456e+0"] {
            XCTAssertEqual(abs(try Calculator.evaluate(entry)), 123456, entry)
            XCTAssertTrue(CalculatorReadoutPrivacy.concealsEntry(entry), entry)
            XCTAssertFalse(VaultCode.isDirectEntry(entry, evaluated: false), entry)
            XCTAssertFalse(CompletedMath.isOperation(entry), entry)
        }
        for entry in ["123456E", "123456E−", "(123456.0E+"] {
            XCTAssertTrue(CalculatorReadoutPrivacy.concealsEntry(entry), entry)
        }
        for entry in ["12345.0", "123456.1", "123456E−1", "123456.0−1", "123456E0+1"] {
            XCTAssertFalse(CalculatorReadoutPrivacy.concealsEntry(entry), entry)
        }
    }

    func testMalformedStandaloneDecimalsStayPrivateBeforeAndAfterErrors() {
        let signed = Calculator.toggleSign("123456")
        for entry in [signed + ".", signed + ".0", "123456..", "123456.0.", "123456E0."] {
            XCTAssertThrowsError(try Calculator.evaluate(entry))
            XCTAssertTrue(CalculatorReadoutPrivacy.concealsEntry(entry), entry)
            XCTAssertFalse(VaultCode.isDirectEntry(entry, evaluated: false))
        }
        for entry in [signed + "+0", signed + "−0", "123456.0×0", "123456E0+0"] {
            XCTAssertFalse(CalculatorReadoutPrivacy.concealsEntry(entry), entry)
        }
    }

    func testPrivateInputNeverBecomesEligibleMath() {
        for value in ["", "7", "123456", "-125", "9.1", "0.0003", "(123456)", "(-42)",
                      "((+42))", "-(2)", "--1", "1E-3", "(1e+3)", "(π)"] {
            XCTAssertFalse(CompletedMath.isOperation(value))
            XCTAssertFalse(CompletedMath.eligible(value, answer: "1"))
        }
        XCTAssertFalse(CompletedMath.eligible("(-42)", answer: "-42"))
        XCTAssertFalse(CompletedMath.eligible("((+42))", answer: "42"))
        XCTAssertFalse(CompletedMath.eligible("123456−123455", answer: "1"))
        for value in ["1+", "123456+1", "12×345678", "sin(1)", "a+2", "1 + 2"] {
            XCTAssertFalse(CompletedMath.eligible(value, answer: "1"))
        }
        XCTAssertFalse(CompletedMath.eligible("12345×11", answer: "135795"))
        XCTAssertTrue(CompletedMath.eligible("128+36", answer: "164"))
        XCTAssertTrue(CompletedMath.eligible("1−3", answer: "-2"))
    }

    func testScientificOperationsRemainInHistory() throws {
        for expression in ["3²", "4³", "5!", "sin(30)", "e−1", "π+1", "(1e-3)−1", "(-42)+1"] {
            XCTAssertNoThrow(try Calculator.evaluate(expression))
            XCTAssertTrue(CompletedMath.isOperation(expression), expression)
        }
    }
}
