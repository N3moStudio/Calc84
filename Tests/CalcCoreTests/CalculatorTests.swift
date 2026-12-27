import XCTest
@testable import CalcCore

final class CalculatorTests: XCTestCase {
    func testToggleSignChangesOnlyCurrentOperand() throws {
        for (expression, expected) in [("5+3", 2.0), ("5−3", 8.0), ("5×3", -15.0),
                                       ("5+sqrt(9)", 2.0), ("5+(2+3)", 0.0),
                                       ("5+1e-3", 4.999), ("5+2^3", 5.125)] {
            let toggled = Calculator.toggleSign(expression)
            XCTAssertEqual(try Calculator.evaluate(toggled), expected, accuracy: 1e-12, expression)
            XCTAssertEqual(Calculator.toggleSign(toggled), expression)
        }
        XCTAssertEqual(Calculator.toggleSign("sqrt(9"), "sqrt(-(9)")
        XCTAssertEqual(Calculator.toggleSign("5+"), "5+")
        XCTAssertEqual(Calculator.toggleSign(""), "")
    }

    func testToggleSignOfDisplayedResult() throws {
        let result = Calculator.display(try Calculator.evaluate("5+3"))
        XCTAssertEqual(try Calculator.evaluate(Calculator.toggleSign(result)), -8)
        XCTAssertEqual(try Calculator.evaluate(Calculator.toggleSign("-8")), 8)
        XCTAssertEqual(try Calculator.evaluate(Calculator.toggleSign("1e+12")), -1e12)
    }

    func testPrecedenceAndParentheses() throws {
        XCTAssertEqual(try Calculator.evaluate("2+3×4"), 14)
        XCTAssertEqual(try Calculator.evaluate("(2+3)×4"), 20)
        XCTAssertEqual(try Calculator.evaluate("2^3^2"), 512)
        XCTAssertEqual(try Calculator.evaluate("-2^2"), -4)
        XCTAssertEqual(try Calculator.evaluate("2^-2"), 0.25)
    }
    func testScientificFunctionsAndAngleModes() throws {
        XCTAssertEqual(try Calculator.evaluate("sin(30)"), 0.5, accuracy: 1e-12)
        XCTAssertEqual(try Calculator.evaluate("cos(π)", degrees: false), -1, accuracy: 1e-12)
        XCTAssertEqual(try Calculator.evaluate("sqrt(81)+log(100)+ln(e)"), 12, accuracy: 1e-12)
        XCTAssertEqual(try Calculator.evaluate("100×15%"), 15)
        XCTAssertEqual(try Calculator.evaluate("1e-3+2"), 2.001, accuracy: 1e-12)
    }
    func testScientificPadPrefixAndPostfixInput() throws {
        XCTAssertEqual(Calculator.applying("sin", to: "2+"), "2+sin(")
        XCTAssertEqual(Calculator.applying("sin", to: "2+30"), "2+sin(30)")
        XCTAssertEqual(Calculator.applying("cube", to: "3+1e-2"), "3+1e-2³")
        XCTAssertEqual(Calculator.applying("square", to: "3×(1+2)"), "3×(1+2)²")
        XCTAssertEqual(Calculator.closingGroups("sin(sqrt(900"), "sin(sqrt(900))")
        XCTAssertEqual(Calculator.closingGroups(")1("), ")1(")
        for (key, input, expected) in [("cube","-2",-8.0), ("square","-3",9.0), ("factorial","5",120.0),
                                      ("ten","2",100.0), ("two","3",8.0), ("reciprocal","4",0.25),
                                      ("log","1000",3.0), ("binarylog","8",3.0), ("cbrt","-8",-2.0),
                                      ("exp","1",M_E), ("sqrt","5+4",7.0)] {
            XCTAssertEqual(try Calculator.evaluate(Calculator.applying(key, to: input)), expected, accuracy: 1e-10, key)
        }
    }

    func testReciprocalKeepsItsOperandGrouped() throws {
        let postfix = Calculator.applying("reciprocal", to: "12÷3")
        let prefix = Calculator.closingGroups(Calculator.applying("reciprocal", to: "12÷") + "3")
        for text in [postfix, prefix] {
            XCTAssertEqual(try Calculator.evaluate(text), 36, accuracy: 1e-12, text)
        }
        let power = Calculator.applying("reciprocal", to: "2^4")
        XCTAssertEqual(try Calculator.evaluate(power), pow(2.0, 0.25), accuracy: 1e-12)
        let half = Calculator.applying("reciprocal", to: "2")
        XCTAssertEqual(try Calculator.evaluate(Calculator.applying("sin", to: half)), sin(0.5 * .pi / 180), accuracy: 1e-12)
        XCTAssertThrowsError(try Calculator.evaluate(Calculator.applying("reciprocal", to: "0")))
    }

    func testClearEntryDropsTheWholeCurrentOperand() throws {
        for current in ["1E−3", "1e+3", "−3", "(2×3)", "sqrt(4+5)", "root(27,3)"] {
            let cleared = Calculator.clearEntry("18+" + current)
            XCTAssertEqual(cleared, "18+", current)
            XCTAssertEqual(try Calculator.evaluate(cleared + "2"), 20, current)
        }
        XCTAssertEqual(Calculator.clearEntry("1E−3"), "")
        XCTAssertEqual(Calculator.clearEntry("5+root(27,3"), "5+root(27,")
    }

    func testKeypadLimitAllowsReplacementAndStartingFromAnAnswer() throws {
        let full = String(repeating: "1+", count: 123) + "10"
        let end = NSRange(location: full.utf16.count, length: 0)
        let first = NSRange(location: 0, length: 1)
        XCTAssertEqual(full.count, 248)
        XCTAssertEqual(try Calculator.evaluate(full), 133)
        XCTAssertFalse(Calculator.canInsertKey(in: full, replacing: end, evaluated: false))
        XCTAssertTrue(Calculator.canInsertKey(in: full, replacing: first, evaluated: false))
        XCTAssertTrue(Calculator.canInsertKey(in: full, replacing: end, evaluated: true))
        let stale = NSRange(location: full.utf16.count, length: 1)
        XCTAssertFalse(Calculator.canInsertKey(in: full, replacing: stale, evaluated: false))
        let shorter = String(full.dropLast())
        let tail = NSRange(location: shorter.utf16.count, length: 0)
        XCTAssertTrue(Calculator.canInsertKey(in: shorter, replacing: tail, evaluated: false))
    }

    func testScientificSecondFunctionsAndDomains() throws {
        for pair in [("asin","sin"), ("acos","cos"), ("atan","tan"),
                     ("asinh","sinh"), ("acosh","cosh"), ("atanh","tanh")] {
            for degrees in [true, false] {
                XCTAssertEqual(try Calculator.evaluate(pair.0 + "(" + pair.1 + "(0.5))", degrees: degrees),
                               0.5, accuracy: 1e-8, pair.0)
            }
        }
        for (key, x, y, expected) in [("root","-27","3",-3.0), ("logbase","81","3",4.0),
                                      ("reversepower","3","2",8.0)] {
            let input = Calculator.closingGroups(Calculator.applying(key, to: x) + y)
            XCTAssertEqual(try Calculator.evaluate(input), expected, accuracy: 1e-12)
        }
        XCTAssertEqual(try Calculator.evaluate("0!+1!+3!²"), 38)
        XCTAssertEqual(try Calculator.evaluate("1.5E−3"), 0.0015)
        for input in ["171!", "(-1)!", "3.2!", "asin(2)", "atanh(1)", "root(-4,2)", "root(5,0)",
                      "logbase(3,1)", "logbase(8,-2)", "logbase(3,)", "1÷(1e200²)", "1÷(171!)"] {
            XCTAssertThrowsError(try Calculator.evaluate(input), input)
        }
    }

    func testRejectsInvalidOrUndefinedExpressions() {
        for input in ["", "2+", "1/0", "sqrt(-1)", "2(3)", "tan(90)", "foo(2)", "2..3", "(3+1", "2;4"] {
            XCTAssertThrowsError(try Calculator.evaluate(input), input)
        }
        XCTAssertThrowsError(try Calculator.evaluate(String(repeating: "(", count: 300)))
    }

    func testDisplayRoundsToTwelveSignificantDigitsAndRemainsAnOperand() throws {
        for (expression, expected) in [("0.1+0.2", "0.3"), ("1/3", "0.333333333333"),
                                       ("2/3", "0.666666666667"), ("-0", "0")] {
            let displayed = Calculator.display(try Calculator.evaluate(expression))
            XCTAssertEqual(displayed, expected, expression)
            XCTAssertEqual(Calculator.display(try Calculator.evaluate(displayed)), expected, expression)
        }
        let large = Calculator.display(try Calculator.evaluate("10^15"))
        XCTAssertEqual(try Calculator.evaluate(large + "/10^15"), 1)
    }

    func testDecimalPointGrammarRejectsAmbiguousSeparators() throws {
        // The keypad and history use a fixed decimal point in every region.
        XCTAssertEqual(try Calculator.evaluate(".5+2.25"), 2.75)
        for expression in ["1,25", "1,234.5", "1.2.3", "2,3,4"] {
            XCTAssertThrowsError(try Calculator.evaluate(expression), expression)
        }
    }

    func testUndefinedAndOverflowingOperandsReportErrorsBeforeTheyCanBecomeFinite() throws {
        for expression in ["1/(1/0)", "sqrt(-1)^0", "1/10^999"] {
            XCTAssertThrowsError(try Calculator.evaluate(expression), expression) { error in
                guard let calculation = error as? CalculationError, case .nonFinite = calculation else {
                    return XCTFail("Expected an undefined result for \(expression)")
                }
            }
        }
        XCTAssertThrowsError(try Calculator.evaluate("1/1e999"))
        XCTAssertEqual(try Calculator.evaluate("1/(1/4)"), 4)
        XCTAssertEqual(try Calculator.evaluate("2^-3"), 0.125)
    }

    func testLongInputAtParserLimitAndRecoveryAfterError() throws {
        let prefix = String(repeating: "1+", count: 127)
        XCTAssertEqual(try Calculator.evaluate(prefix + "10"), 137)
        XCTAssertThrowsError(try Calculator.evaluate(prefix + "100"))
        XCTAssertEqual(try Calculator.evaluate("6/2"), 3)
    }
    func testScientificExtremesAndBoundedUnicodeInput() throws {
        XCTAssertEqual(try Calculator.evaluate("asinh(1e308)"), asinh(1e308), accuracy: 1e-12)
        XCTAssertEqual(try Calculator.evaluate("acosh(1e308)"), acosh(1e308), accuracy: 1e-12)
        XCTAssertEqual(try Calculator.evaluate("1e−3 × 10³ + 64 ÷ 8²"), 2)
        XCTAssertEqual(try Calculator.evaluate("−−π"), Double.pi)
        XCTAssertEqual(try Calculator.evaluate("−0").bitPattern, 0)
        XCTAssertEqual(try Calculator.evaluate(String(repeating: "−", count: 255) + "2"), -2)
        for text in ["2\0+4", "2@3", "ππ", "²", "1\u{301}", String(repeating: "−", count: 256) + "2"] {
            XCTAssertThrowsError(try Calculator.evaluate(text))
        }
    }
}
