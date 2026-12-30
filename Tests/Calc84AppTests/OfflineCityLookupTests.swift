import XCTest
@testable import Calc84

final class OfflineCityLookupTests: XCTestCase {
    func testBundledCitiesAndSmallTowns() {
        XCTAssertEqual(OfflineCityLookup.nearby(latitude: 40.744, longitude: -74.0324), "Hoboken, NJ")
        XCTAssertEqual(OfflineCityLookup.nearby(latitude: 47.386, longitude: -122.8276), "Allyn, WA")
        XCTAssertEqual(OfflineCityLookup.nearby(latitude: 37.323, longitude: -122.03218), "Cupertino, CA")
        for (lat, lon, name, code) in [(48.8534, 2.3488, "Paris", "FR"),
                                      (-23.5475, -46.63611, "São Paulo", "BR"),
                                      (-33.8688, 151.2093, "Sydney", "AU")] {
            let country = Locale.current.localizedString(forRegionCode: code) ?? code
            XCTAssertEqual(OfflineCityLookup.nearby(latitude: lat, longitude: lon), "\(name), \(country)")
        }
    }

    func testInvalidOrRemoteCoordinatesDoNotSuggestAPlace() {
        let inputs: [(Double?, Double?)] = [
            (nil, -74), (41, nil), (.nan, 0), (0, .infinity), (91, 0), (0, -181),
            (90, 180), (-90, -180), (0, 0), (0, -150)
        ]
        for (latitude, longitude) in inputs {
            XCTAssertNil(OfflineCityLookup.nearby(latitude: latitude, longitude: longitude))
        }
    }

    // One fictional center just west of the date line, with a 3 km radius.
    private func fixture(radius: UInt8 = 3) -> Data {
        var data = Data("C84GEO01".utf8)
        for value in [1, 5, 0, 17_999_000, 0] {
            withUnsafeBytes(of: UInt32(value).littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: [5, radius])
        data.append(contentsOf: "FJReefs".utf8)
        return data
    }

    func testDateLineAndDistanceLimits() throws {
        for radius: UInt8 in [3, 6, 10] {
            let lookup = try XCTUnwrap(OfflineCityLookup(data: fixture(radius: radius)))
            let locale = Locale(identifier: "en_US")
            XCTAssertEqual(lookup.nearest(latitude: 0, longitude: -179.99, locale: locale), "Reefs, Fiji")
            XCTAssertEqual(lookup.nearest(latitude: Double(radius) / 112, longitude: 179.99, locale: locale), "Reefs, Fiji")
            XCTAssertNil(lookup.nearest(latitude: Double(radius) / 110, longitude: 179.99, locale: locale))
        }
    }

    func testDamagedTablesReturnNoLabel() throws {
        let data = fixture()
        for length in 0..<data.count {
            XCTAssertNil(OfflineCityLookup(data: data.prefix(length)))
        }
        for offset in [0, 8, 12, 24, 28, 29, 32] {
            var broken = data
            broken[offset] = 255
            XCTAssertNil(OfflineCityLookup(data: broken)?.nearest(latitude: 0, longitude: 179.99))
        }
    }
}
