import XCTest
@testable import CalcCore

final class AppearancePolicyTests: XCTestCase {
    func testViewerControlContrastOverBlackAndWhiteMedia() {
        func luminance(_ rgb: Int, opacity: Double = 1, over background: Double = 0) -> Double {
            func channel(_ shift: Int) -> Double {
                let value = Double((rgb >> shift) & 255) / 255 * opacity + (1 - opacity) * background
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
        }
        func ratio(_ a: Double, _ b: Double) -> Double { (max(a, b) + 0.05) / (min(a, b) + 0.05) }
        // Reproduces the old failure when light-mode glyphs sit on dark video.
        let lightInk = luminance(Calc84Theme.light.hex(.text, dark: false))
        XCTAssertLessThan(ratio(lightInk, luminance(0x101010)), 1.2)
        for theme in Calc84Theme.allCases {
            for systemDark in [false, true] {
                let dark = theme.isDark(systemDark: systemDark)
                let ink = luminance(theme.hex(.text, dark: dark))
                let accent = luminance(theme.hex(.accent, dark: dark))
                for backdrop in [0.0, 1.0] {
                    for opacity in [Calc84Theme.mediaControlSurfaceOpacity, 1.0] {
                        let surface = luminance(theme.hex(.surface, dark: dark), opacity: opacity, over: backdrop)
                        XCTAssertGreaterThanOrEqual(ratio(ink, surface), 4.5, theme.rawValue)
                        XCTAssertGreaterThanOrEqual(ratio(accent, surface), 4.5, theme.rawValue)
                    }
                }
            }
        }
    }

    func testPowerPrivacyAndAccessibilityAllGatePlayback() {
        for active in [false, true] { for visible in [false, true] {
            for motion in [false, true] { for power in [false, true] { for heat in [false, true] {
                let expected = active && visible && !motion && !power && !heat
                XCTAssertEqual(WallpaperPolicy.plays(active: active, visible: visible, reduceMotion: motion,
                    lowPower: power, thermallyLimited: heat), expected)
            } } }
        } }
    }
    func testVideoPreferencesCannotBecomePaths() {
        for value in ["../private.mov", "/tmp/movie", "file:///tmp/a.mov", "", "https://example.com/video"] {
            XCTAssertNil(WallpaperPolicy.videoID(value))
        }
        let id = UUID()
        XCTAssertEqual(WallpaperPolicy.videoID(id.uuidString), id)
        XCTAssertNotEqual(AppearanceArea.calculator.videoKey, AppearanceArea.library.videoKey)
    }
    func testVideoBoundsRejectInvalidDurations() {
        for value in [Double.nan, .infinity, -.infinity, 0, -1] { XCTAssertNil(WallpaperPolicy.clipDuration(value)) }
        XCTAssertEqual(WallpaperPolicy.clipDuration(4.5), 4.5)
        XCTAssertEqual(WallpaperPolicy.clipDuration(300), 30)
    }
    func testDimmingCannotLoseMinimumContrastScrim() {
        XCTAssertEqual(WallpaperPolicy.dimming(.nan), 0.55)
        XCTAssertEqual(WallpaperPolicy.dimming(-1), 0.25)
        XCTAssertEqual(WallpaperPolicy.dimming(3), 0.85)
    }
}

