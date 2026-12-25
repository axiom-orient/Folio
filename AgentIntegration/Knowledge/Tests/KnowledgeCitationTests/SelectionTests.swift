import Foundation
import KnowledgeCitations
import PageIndex
import XCTest

final class SelectionTests: XCTestCase {
    private func select(_ lines: ClosedRange<Int>, source: SourceID = "paper",
                        space: SourceLocationSpace = .line) throws -> LineSelection {
        let binding = try SourceBinding(sourceID: "paper", workspaceID: UUID(),
                                        documentID: "entry", relativePath: "note.md")
        let range = try SourceRange(space: space, start: 1, end: 81)
        let anchor = SourceAnchor(sourceID: source, sourceVersionChecksum: "snapshot",
                                  nodeID: "node", sectionPath: [], range: range, snippet: "")
        return try LineSelection(binding: binding, anchor: anchor, lines: lines)
    }

    func testBoundedOriginalLines() throws {
        XCTAssertEqual(try select(2...81).lines, 2...81)
        for lines in [0...1, 1...81, 81...82] {
            XCTAssertThrowsError(try select(lines)) { error in
                XCTAssertEqual(error as? CitationFailure, .invalidSelection)
            }
        }
    }

    func testDocumentAndCoordinateIdentity() {
        XCTAssertThrowsError(try select(1...1, source: "other")) { error in
            XCTAssertEqual(error as? CitationFailure, .wrongSource)
        }
        XCTAssertThrowsError(try select(1...1, space: .page)) { error in
            XCTAssertEqual(error as? CitationFailure, .unsupportedRepresentation)
        }
    }
}
