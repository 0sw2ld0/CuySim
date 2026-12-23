import XCTest
@testable import CuySimCore

final class DefaultsTests: XCTestCase {
    /// Escribe el valor como lo haría la app y lo vuelve a leer.
    private func roundTrip(_ type: DefaultsType, _ text: String) throws -> DefaultsEntry? {
        let fragment = try DefaultsValue.fragment(type, text)
        let document = "<plist version=\"1.0\"><dict><key>k</key>\(fragment)</dict></plist>"
        return try Simctl.parseDefaults(Data(document.utf8)).first
    }

    func testKeepsTypeAndValue() throws {
        let cases: [(DefaultsType, String)] = [
            (.string, ""), (.string, "  a \n b "), (.string, "\n"), (.string, "<b>&amp;</b> 🐹 ñ"), (.string, "5"), (.string, "a\u{1}b"),
            (.integer, "-7"), (.integer, "18446744073709551615"), (.real, "2.0"), (.real, "0.1"),
            (.boolean, "true"), (.boolean, "false"), (.date, "2026-12-31T23:59:00Z"), (.data, "00ff10"), (.data, "")]
        for (type, text) in cases {
            let entry = try XCTUnwrap(roundTrip(type, text), "\(type) \(text)")
            XCTAssertEqual(entry.type, type, text)
            XCTAssertEqual(entry.text, text)
        }
    }

    func testReadsWhatAppsStore() throws {
        let stored: [String: Any] = ["entero": 1, "decimal": 1.0, "si": true, "json": Data(#"{"a":1}"#.utf8),
                                     "bytes": Data([0, 255]), "lista": ["a", 2, ["x": false]] as [Any]]
        let data = try PropertyListSerialization.data(fromPropertyList: stored, format: .binary, options: 0)
        let entries = Dictionary(uniqueKeysWithValues: try Simctl.parseDefaults(data).map { ($0.key, $0) })
        XCTAssertEqual(entries["entero"]?.type, .integer)
        XCTAssertEqual(entries["decimal"]?.type, .real, "1.0 no se confunde con un entero")
        XCTAssertEqual(entries["si"]?.type, .boolean, "true no se confunde con un 1")
        XCTAssertEqual(entries["json"]?.summary, #"7 bytes · {"a":1}"#)
        XCTAssertEqual(entries["bytes"]?.summary, "2 bytes")
        let list = try XCTUnwrap(entries["lista"])
        XCTAssertEqual(list.type, .array)
        let copy = try DefaultsValue.object(.array, list.text) as? NSArray
        XCTAssertEqual(copy, stored["lista"] as? NSArray)
    }

    func testRejectsWhatDoesNotFitTheType() {
        let cases: [(DefaultsType, String)] = [
            (.integer, "2.5"), (.integer, ""), (.real, "2,5"), (.boolean, "quizá"), (.date, "ayer"), (.data, "abc"), (.data, "zz"),
            (.data, "+1"), (.array, "<dict/>"), (.array, "<array>"), (.dictionary, "hola"), (.string, "a\0b")]
        for (type, text) in cases { XCTAssertThrowsError(try DefaultsValue.fragment(type, text), "\(type) \(text)") }
    }

    func testNewKeysStartValid() {
        for type in DefaultsType.allCases {
            XCTAssertNoThrow(try DefaultsValue.fragment(type, DefaultsValue.initialText(type)), type.rawValue)
        }
    }

    func testParsesSharedGroups() {
        let groups = Simctl.parseGroups(Data("group.b\t/x/B\ngroup.a\t/x/Con espacio\n\n".utf8))
        XCTAssertEqual(groups.map(\.name), ["group.a", "group.b"])
        XCTAssertEqual(groups.first?.path, "/x/Con espacio/Library/Preferences/group.a.plist")
        XCTAssertTrue(Simctl.parseGroups(Data("No groups".utf8)).isEmpty)
    }
}

final class StatusBarTests: XCTestCase {
    func testDefaultIsTheCleanBar() throws {
        XCTAssertEqual(try StatusBar().arguments(), [
            "--time", "9:41", "--dataNetwork", "wifi", "--wifiMode", "active", "--wifiBars", "3", "--cellularMode", "active",
            "--cellularBars", "4", "--batteryState", "discharging", "--batteryLevel", "100"])
    }

    func testMobileNetworkTurnsWifiOff() throws {
        var bar = StatusBar()
        bar.network = .g5
        bar.signal = .two
        bar.carrier = "Mi Operador"
        let arguments = try bar.arguments()
        XCTAssertFalse(arguments.contains("--wifiMode"), "con Wi-Fi, iOS no enseña 5G")
        XCTAssertTrue(arguments.contains("Mi Operador"))
        bar.signal = .none
        XCTAssertTrue(try bar.arguments().contains("notSupported"))
    }

    func testRejectsBadValues() {
        for time in ["", "24:00", "9:60", "Hola", "2:05 PM"] {
            var bar = StatusBar()
            bar.time = time
            XCTAssertThrowsError(try bar.arguments(), time)
        }
        var bar = StatusBar()
        bar.batteryLevel = 101
        XCTAssertThrowsError(try bar.arguments())
    }

    func testDetectsAnyOverride() {
        let title = "Current Status Bar Overrides:\n=============================\n"
        XCTAssertFalse(Simctl.isOverridden(title))
        XCTAssertTrue(Simctl.isOverridden(title + "Battery State: 1, Battery Level: 37, Not Charging: 0\n"))
    }
}
