import XCTest
@testable import CuySimCore

final class AppToolsTests: XCTestCase {
    func testLaunchArguments() throws {
        XCTAssertEqual(LaunchOptions().arguments, [])
        XCTAssertEqual(LaunchOptions(language: "ja").arguments, ["-AppleLanguages", "(\"ja\")", "-AppleLocale", "ja_JP"])
        XCTAssertEqual(LaunchOptions(language: "pt-BR").arguments.last, "pt_BR")
        XCTAssertEqual(LaunchOptions(language: "zh-Hans").arguments.last, "zh_CN")
        XCTAssertEqual(LaunchOptions(pseudolanguage: .double).arguments, ["-NSDoubleLocalizedStrings", "YES"])
        XCTAssertEqual(LaunchOptions(timeZone: "Asia/Tokyo").environment, ["SIMCTL_CHILD_TZ": "Asia/Tokyo"])
        XCTAssertEqual(LaunchOptions(language: "ja").environment, [:])
    }

    func testRejectsUnknownLanguagesAndZones() throws {
        for good in ["en", "pt-BR", "zh-Hans", "zh-Hant-TW", "es_PE", "fil"] {
            XCTAssertNoThrow(try LaunchOptions(language: good).validated(), good)
        }
        for bad in ["", "e", "japonés", "ja\") (", "en US"] {
            XCTAssertThrowsError(try LaunchOptions(language: bad).validated(), bad)
        }
        XCTAssertNoThrow(try LaunchOptions(timeZone: "America/Lima").validated())
        XCTAssertThrowsError(try LaunchOptions(timeZone: "Asia/Tokio").validated())
    }

    func testReadsAccessibility() throws {
        let data = try PropertyListSerialization.data(fromPropertyList: [
            "ReduceMotionEnabled": true, "ButtonShapesEnabled": 1, "DifferentiateWithoutColor": false, "Otra": true,
        ], format: .xml, options: 0)
        XCTAssertEqual(try Simctl.parseAccessibility(data), [.reduceMotion, .buttonShapes])
        let empty = try PropertyListSerialization.data(fromPropertyList: [String: Any](), format: .xml, options: 0)
        XCTAssertEqual(try Simctl.parseAccessibility(empty), [])
    }

    func testEverySettingHasItsOwnKeyAndNotices() {
        XCTAssertEqual(Set(AccessibilitySetting.allCases.map(\.key)).count, AccessibilitySetting.allCases.count)
        XCTAssertEqual(Set(AccessibilitySetting.allCases.map(\.notices)).count, AccessibilitySetting.allCases.count)
    }
}
