import PreviewCore
import XCTest

final class NamePolicyTests: XCTestCase {
    func testBuiltInNamesAreReservedIgnoringCaseAndSpaces() {
        for name in ["Solo", " solo ", "SOLO", "Independent", "independent"] {
            XCTAssertEqual(NamePolicy.problem(with: name, existing: []), .reserved, name)
        }
        XCTAssertNil(NamePolicy.problem(with: "Solo Project", existing: []))
    }

    func testDuplicatesAreTakenIgnoringCaseSpacesAndAccents() {
        XCTAssertEqual(NamePolicy.problem(with: " resume ", existing: ["Résumé"]), .taken)
        XCTAssertNil(NamePolicy.problem(with: "Reading", existing: ["Review"]))
        XCTAssertNil(NamePolicy.problem(with: "  ", existing: ["Review"]))
    }

    func testAvailableAppendsTheNextFreeNumber() {
        XCTAssertEqual(NamePolicy.available("notes", existing: []), "notes")
        XCTAssertEqual(NamePolicy.available("notes", existing: ["Notes", "notes 2"]), "notes 3")
        XCTAssertEqual(NamePolicy.available("Solo", existing: []), "Solo 2")
    }
}
