import XCTest
@testable import CuySimCore

final class KeyboardTests: XCTestCase {
    private let early = Date(timeIntervalSinceReferenceDate: 100), late = Date(timeIntervalSinceReferenceDate: 200)
    private func state(_ keyboard: String?, _ date: Date? = nil) -> KeyboardState { KeyboardState(current: keyboard, updated: date ?? early) }

    func testReadsCurrentKeyboardWithItsVariant() throws {
        func read(_ values: [String: Any]) throws -> KeyboardState {
            try Simctl.parseKeyboardState(PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0))
        }
        XCTAssertEqual(try read(["KeyboardsCurrentAndNext": ["es_419@sw=QWERTY-Spanish;hw=Automatic", "en_US@sw=QWERTY;hw=Automatic"],
                                 "KeyboardInputModeUpdateDate": early]), state("es_419"))
        XCTAssertEqual(try read(["KeyboardsCurrentAndNext": ["emoji@sw=Emoji", "en_US@sw=QWERTY;hw=Automatic"]]).current, "en_US")
        XCTAssertEqual(try read([:]), KeyboardState(current: nil, updated: nil))
        let global = try PropertyListSerialization.data(fromPropertyList: ["AppleKeyboards": ["es_ES@sw=QWERTY-Spanish;hw=Automatic"]], format: .xml, options: 0)
        XCTAssertEqual(try Simctl.parseFirstKeyboard(global), "es_ES")
    }

    func testRemembersTheKeyboardBeforeChangingIt() throws {
        let plan = KeyboardNote.plan("en", over: state("es_419"), previous: nil)
        XCTAssertEqual(plan.keyboard, "en")
        let note = try XCTUnwrap(plan.note)
        XCTAssertEqual(note.original, "es_419")
        XCTAssertFalse(note.isRestored)
        // Sobrevive en disco.
        XCTAssertEqual(try JSONDecoder().decode(KeyboardNote.self, from: JSONEncoder().encode(note)), note)
    }

    func testKeepsTheVariantIfTheLanguageIsTheSame() {
        let plan = KeyboardNote.plan("es", over: state("es_419"), previous: nil)
        XCTAssertEqual(plan.keyboard, "es_419")
        XCTAssertNil(plan.note)
        XCTAssertNil(KeyboardNote.plan("en", over: KeyboardState(current: nil, updated: nil), previous: nil).note)
    }

    func testAfterACrashTheOriginalIsNotTheOneCuySimSet() throws {
        let note = try XCTUnwrap(KeyboardNote.plan("en", over: state("es_419"), previous: nil).note)
        let again = KeyboardNote.plan("fr", over: state("en_US", late), previous: note)
        XCTAssertEqual(again.note?.original, "es_419")
        // Se cambió dos veces sin que iOS apuntara la segunda.
        XCTAssertEqual(again.note?.isSuperseded(by: state("en_US", late)), false)
    }

    func testRespectsAKeyboardChosenLater() throws {
        let note = try XCTUnwrap(KeyboardNote.plan("en", over: state("es_419"), previous: nil).note)
        XCTAssertFalse(note.isSuperseded(by: state("en_US", late)))
        XCTAssertFalse(note.isSuperseded(by: state("es_419")))
        XCTAssertTrue(note.isSuperseded(by: state("fr_FR", late)))
        XCTAssertTrue(note.isSuperseded(by: state("es_ES", late)))
        XCTAssertEqual(KeyboardNote.plan("en", over: state("fr_FR", late), previous: note).note?.original, "fr_FR")
    }

    func testAReturnedKeyboardIOSHasNotWrittenDown() throws {
        let note = try XCTUnwrap(KeyboardNote.plan("en", over: state("es_419"), previous: nil).note).restored(at: early.addingTimeInterval(5))
        // iOS sigue diciendo inglés, con una fecha anterior a la devolución: en realidad es español.
        XCTAssertFalse(note.isSettled(by: state("en_US")))
        XCTAssertEqual(KeyboardNote.plan("en", over: state("en_US"), previous: note).note?.original, "es_419")
        // Ya lo apuntó.
        XCTAssertTrue(note.isSettled(by: state("es_419", late)))
        // Después elegiste inglés de verdad.
        XCTAssertTrue(note.isSettled(by: state("en_US", late)))
        XCTAssertNil(KeyboardNote.plan("en", over: state("en_US", late), previous: note).note)
    }

    func testReadsTheFileIfSimctlDoesNotAnswer() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cuysim-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let preferences = folder.appendingPathComponent("Library/Preferences")
        try FileManager.default.createDirectory(at: preferences, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["KeyboardsCurrentAndNext": ["fr_FR@sw=AZERTY-French;hw=Automatic"]], format: .binary, options: 0)
            .write(to: preferences.appendingPathComponent("com.apple.keyboard.preferences.plist"))
        var device = Device(udid: "no-existe", name: "", runtime: "", type: nil, isBooted: true, dataPath: folder.path)
        let read = await Simctl.keyboardState(device, limit: .milliseconds(10))
        XCTAssertEqual(read, KeyboardState(current: "fr_FR", updated: nil))
        device.dataPath = nil
        let unknown = await Simctl.keyboardState(device, limit: .milliseconds(10))
        XCTAssertNil(unknown)
    }

    func testUnknownSimulatorKeepsItsKeyboard() async {
        let changed = await Simctl.setKeyboard("no-existe", "en")
        XCTAssertEqual(changed, false)
    }
}
