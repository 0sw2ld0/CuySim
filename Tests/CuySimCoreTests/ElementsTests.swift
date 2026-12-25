import CoreGraphics
import XCTest
@testable import CuySimCore

final class ElementsTests: XCTestCase {
    private func element(_ role: String, _ label: String, id: String = "", value: String = "", _ frame: CGRect = CGRect(x: 10, y: 100, width: 100, height: 44)) -> ScreenElement {
        ScreenElement(role: role, label: label, value: value, identifier: id, frame: frame)
    }

    func testReading() throws {
        func raw(_ role: String, _ frame: CGRect, _ more: [String: Any] = [:]) -> [String: Any] {
            ["role": role, "frame": NSValue(rect: frame)].merging(more) { $1 }
        }
        let reading = try XCTUnwrap(ScreenReading([
            raw("AXApplication", CGRect(x: 0, y: 0, width: 402, height: 874), ["label": "Trails"]),
            raw("AXGroup", CGRect(x: 0, y: 0, width: 402, height: 874)),
            raw("AXCheckBox", CGRect(x: 10, y: 10, width: 60, height: 30), ["subrole": "AXSwitch", "label": " Avisos ", "value": "1", "enabled": false]),
            raw("AXTextField", CGRect(x: 10, y: 60, width: 60, height: 30), ["value": "Correo"]),
            raw("AXButton", CGRect(x: 10, y: 900, width: 60, height: 30), ["label": "Más abajo"]),
            raw("AXButton", .zero, ["label": "Vacío"]),
        ]))
        XCTAssertEqual(reading.app, "Trails")
        XCTAssertEqual(reading.elements.map(\.role), ["switch", "field", "button"], "sin las cajas mudas ni lo que no ocupa nada")
        XCTAssertEqual(reading.elements[0].label, "Avisos")
        XCTAssertFalse(reading.elements[0].enabled)
        XCTAssertEqual(reading.visible.count, 2)
        XCTAssertNil(ScreenReading([]))
        XCTAssertNil(ScreenReading([raw("AXApplication", .zero)]))
    }

    func testFindsOneTarget() throws {
        let screen = [element("button", "Guardar", id: "save"), element("button", "Guardar como…"), element("text", "Más"), element("button", "Más"), element("button", "Más", id: "otro")]
        XCTAssertEqual(try ElementQuery(label: "guardar").target(in: screen).identifier, "save", "el nombre exacto gana")
        XCTAssertEqual(ElementQuery(label: "guard").matches(in: screen).count, 2)
        XCTAssertEqual(ElementQuery(label: "mas").matches(in: screen).count, 3, "las tildes no importan")
        XCTAssertEqual(try ElementQuery(identifier: "otro").target(in: screen).label, "Más")
        XCTAssertThrowsError(try ElementQuery(label: "Más").target(in: screen), "dos botones iguales: no se elige uno al azar")
        XCTAssertThrowsError(try ElementQuery(label: "Borrar").target(in: screen))
        XCTAssertEqual(try ElementQuery(label: "Fila").target(in: [element("text", "Fila"), element("button", "Fila", id: "b")]).identifier, "b", "se toca el control")
    }

    func testAuditLabelsAndSizes() {
        let size = CGSize(width: 402, height: 874)
        func kinds(_ element: ScreenElement) -> [AccessibilityIssue.Kind] { AccessibilityAudit.run([element], size: size).map(\.kind) }
        XCTAssertEqual(kinds(element("button", "Guardar")), [])
        XCTAssertEqual(kinds(element("button", "")), [.missingLabel])
        XCTAssertEqual(kinds(element("field", "", value: "Correo")), [], "VoiceOver lee el texto de ejemplo")
        XCTAssertEqual(kinds(element("field", "")), [.missingLabel])
        XCTAssertEqual(kinds(element("text", "")), [])
        XCTAssertEqual(kinds(element("image", "star.fill")), [.fileNameLabel])
        XCTAssertEqual(kinds(element("button", "Botón guardar")), [.redundantLabel])
        XCTAssertEqual(kinds(element("button", "Botón")), [])
        XCTAssertEqual(kinds(element("button", "Botón de acción")), [])
        XCTAssertEqual(kinds(element("button", "Save button")), [.redundantLabel])
        XCTAssertEqual(kinds(element("button", "x", CGRect(x: 10, y: 100, width: 20, height: 20))), [.smallTarget])
        XCTAssertEqual(kinds(element("switch", "Avisos", CGRect(x: 10, y: 100, width: 60, height: 28))), [], "un interruptor de Apple mide 28")
        XCTAssertEqual(kinds(element("button", "x", CGRect(x: 10, y: -10, width: 60, height: 20))), [], "a medias fuera de la pantalla no se sabe")
        for good in ["wi-fi", "apple.com", "5-10", "Paso 1.2", "v2.0"] { XCTAssertFalse(AccessibilityAudit.isFileName(good), good) }
        for bad in ["ic_back", "chevron.left", "IMG_0231.PNG", "logo.svg"] { XCTAssertTrue(AccessibilityAudit.isFileName(bad), bad) }
    }

    /// Un bloque del color `ink` sobre `paper`, con la altura de una letra.
    private func contrast(ink: CGFloat, paper: CGFloat, height: CGFloat = 12) throws -> (ratio: Double, needed: Double)? {
        let context = try XCTUnwrap(CGContext(data: nil, width: 300, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: Frame.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(Frame.color(paper, paper, paper)); context.fill(CGRect(x: 0, y: 0, width: 300, height: 120))
        context.setFillColor(Frame.color(ink, ink, ink))
        for x in stride(from: 30, to: 270, by: 24) { context.fill(CGRect(x: CGFloat(x), y: 20, width: 9, height: height * 3)) }
        return AccessibilityAudit.contrast(of: CGRect(x: 0, y: 0, width: 100, height: 40), in: try Pixels(XCTUnwrap(context.makeImage())), scale: 3)
    }

    func testContrast() throws {
        let black = try XCTUnwrap(contrast(ink: 0, paper: 1)), gray = try XCTUnwrap(contrast(ink: 0.75, paper: 1))
        XCTAssertEqual(black.ratio, 21, accuracy: 0.1)
        XCTAssertEqual(gray.ratio, 1.83, accuracy: 0.05)
        XCTAssertEqual(gray.needed, 4.5)
        XCTAssertEqual(try XCTUnwrap(contrast(ink: 1, paper: 0, height: 20)).needed, 3, "una letra grande necesita menos")
        XCTAssertNil(try contrast(ink: 0.5, paper: 0.5), "no hay nada escrito")
    }
}
