import XCTest
import UIKit
import ActivityKit
@testable import Calc84

@MainActor
final class ActivityPrivacyTests: XCTestCase {
    typealias State = CalculatorAttributes.ContentState

    func testOnlyApprovedCompletedMathCanEnterActivityState() throws {
        func calculation(_ expression: String, _ answer: String, share: Bool = true) -> State.Calculation? {
            CalculatorActivity.approved(.init(expression: expression, result: answer,
                                              degrees: true, scientific: false), sharing: share)
        }
        XCTAssertNil(calculation("128+36", "164", share: false))
        XCTAssertNil(calculation("123456", "123456"))
        XCTAssertNil(calculation("(-42)", "-42"))
        XCTAssertNil(calculation("((+42))", "42"))
        XCTAssertNil(calculation("123456−123455", "1"))
        XCTAssertNil(calculation("1+", "1"))
        XCTAssertNil(calculation("128+36", "42"))
        XCTAssertNil(calculation("1÷0", "Error"))
        let math = try XCTUnwrap(calculation("128+36", "164"))
        XCTAssertEqual(math.equation, "128 + 36")
        XCTAssertEqual(math.answer, "164")
        XCTAssertEqual(State.emptyLine, "nooo come back and do sum mathhh")
        let encoder = JSONEncoder()
        for icon in HomeIcon.allCases {
            let empty = State(mark: icon.rawValue, calculation: nil)
            XCTAssertNil(empty.compact)
            let data = try encoder.encode(empty)
            let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: String])
            XCTAssertEqual(fields, ["mark": icon.rawValue])
            let full = State(mark: icon.rawValue, calculation: math)
            XCTAssertEqual(full.compact, "164")
            XCTAssertEqual(try JSONDecoder().decode(State.self, from: encoder.encode(full)), full)
        }
        XCTAssertNil(State(mark: "Division", calculation: .init(equation: "1 ÷ 3", answer: "0.333333333333")).compact)
    }

    func testInstalledWidgetHasEveryStandaloneMarkAndCorrectIdentity() throws {
        let info = Bundle.main.infoDictionary
        XCTAssertEqual(info?["NSSupportsLiveActivities"] as? Bool, true)
        let folder = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let widget = try XCTUnwrap(Bundle(url: folder.appendingPathComponent("CalculatorActivity.appex")))
        XCTAssertEqual(widget.bundleIdentifier, "studio.n3mo.calc84.activity")
        XCTAssertEqual(widget.infoDictionary?["CFBundleVersion"] as? String, info?["CFBundleVersion"] as? String)
        XCTAssertNotNil(widget.executableURL)
        for icon in HomeIcon.allCases {
            let url = try XCTUnwrap(widget.url(forResource: icon.rawValue, withExtension: "png"))
            let image = try XCTUnwrap(UIImage(contentsOfFile: url.path)?.cgImage)
            XCTAssertTrue([CGImageAlphaInfo.first, .last, .premultipliedLast, .premultipliedFirst].contains(image.alphaInfo))
        }
    }
}
