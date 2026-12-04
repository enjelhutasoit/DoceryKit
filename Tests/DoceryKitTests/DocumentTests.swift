import Foundation
import XCTest
@testable import DoceryKit

final class DocumentTests: XCTestCase {
    func testFormatRequiresSignatureAndExtension() throws {
        XCTAssertEqual(try DocumentFormat.detect(name: "Survey.PDF", prefix: Data("%PDF-".utf8)), .pdf)
        XCTAssertEqual(try DocumentFormat.detect(name: "Harbor.jpg", prefix: Data([255, 216, 255])), .jpeg)
        XCTAssertThrowsError(try DocumentFormat.detect(name: "Survey.png", prefix: Data("%PDF-".utf8)))
        XCTAssertThrowsError(try DocumentFormat.detect(name: "Survey.zip", prefix: Data("%PDF-".utf8)))
    }

    func testDecodesServerReceiptAndPreviouslyEncodedID() throws {
        let uuid = UUID()
        let receipt = Data(#"{"id":"\#(uuid.uuidString)","name":"Fiction.pdf","size":12,"type":"pdf"}"#.utf8)
        let document = try JSONDecoder().decode(Document.self, from: receipt)
        XCTAssertEqual(document.id.rawValue, uuid)

        let stored = Data(#"{"rawValue":"\#(uuid.uuidString)"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(DocumentID.self, from: stored), document.id)
    }

    func testDocumentIDRoundTrips() throws {
        let id = DocumentID(rawValue: UUID())
        let data = try JSONEncoder().encode(id)
        XCTAssertEqual(try JSONDecoder().decode(UUID.self, from: data), id.rawValue)
        XCTAssertEqual(try JSONDecoder().decode(DocumentID.self, from: data), id)
    }
}
