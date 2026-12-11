import Foundation
import XCTest
import FolioCore
import FolioKnowledgeApple

@MainActor final class OriginalLibraryTests: XCTestCase {
  func testExactBytesApprovalKeyVersionsDuplicatesAndReopen() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }
    let root = base.appendingPathComponent("Sources")
    let state = base.appendingPathComponent("State")
    let bytes = Data("# Exact original\r\n\r\n고유검색어 folio-contract-20261205\r\n".utf8)
    let plan = try WikiOriginalLibrary.prepare(at: root, bytes: bytes, filename: "original.md", operationID: UUID())
    XCTAssertFalse(FileManager.default.fileExists(atPath: root.path), "Prepare must not create any domain state")
    try FolioSession.createWorkspace(at: root, name: "Original test", workspaceID: plan.workspaceID)
    let session = FolioSession(configuration: try .init(stateDirectory: state, namespace: "original-test"))
    try await session.openWorkspace(at: root)
    let first = try await session.executeOriginalImport(plan, idempotencyKey: "approval-derived-key-1")
    XCTAssertEqual(try WikiOriginalLibrary.original(at: root, documentID: first.documentID), bytes)
    XCTAssertEqual(first.version.number, 1)
    XCTAssertTrue(first.projectionUpdated)
    XCTAssertEqual(first.idempotencyKeySHA256.count, 64)
    let repeated = try await session.executeOriginalImport(plan, idempotencyKey: "approval-derived-key-1")
    XCTAssertEqual(first, repeated)
    do {
      _ = try await session.executeOriginalImport(plan, idempotencyKey: "other-approval")
      XCTFail("A different approval must not recover this operation")
    } catch {}
    let duplicate = try WikiOriginalLibrary.prepare(at: root, bytes: bytes, filename: "copy.md", operationID: UUID())
    XCTAssertTrue(duplicate.duplicate)
    let skipped = try await session.executeOriginalImport(duplicate, idempotencyKey: "duplicate-approval")
    XCTAssertEqual(skipped.documentID, first.documentID)
    XCTAssertEqual(try WikiOriginalLibrary.documents(at: root).count, 1)
    let search = try await session.search("folio-contract-20261205")
    XCTAssertFalse(search.isEmpty)
    let secondBytes = bytes + Data("Second version\n".utf8)
    let update = try WikiOriginalLibrary.prepare(at: root, bytes: secondBytes, filename: "original.md",
      operationID: UUID(), documentID: first.documentID, expectedVersion: 1)
    let second = try await session.executeOriginalImport(update, idempotencyKey: "version-2-approval")
    XCTAssertEqual(second.version.number, 2)
    XCTAssertEqual(try WikiOriginalLibrary.original(at: root, documentID: first.documentID, version: 1), bytes)
    XCTAssertEqual(try WikiOriginalLibrary.original(at: root, documentID: first.documentID, version: 2), secondBytes)
    try await session.close()
    try await session.openWorkspace(at: root)
    let observed = try WikiOriginalLibrary.operation(at: root, operationID: plan.operationID)
    XCTAssertEqual(observed.state, .committed)
    XCTAssertEqual(observed.receipt, first)
    try await session.close()
  }

  func testStalePrepareAndTamperedOriginalNeverBecomeSuccess() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }
    let root = base.appendingPathComponent("Sources")
    let p1 = try WikiOriginalLibrary.prepare(at: root, bytes: Data("first".utf8), filename: "first.txt", operationID: UUID())
    try FolioSession.createWorkspace(at: root, name: "Test", workspaceID: p1.workspaceID)
    let session = FolioSession(configuration: try .init(stateDirectory: base.appendingPathComponent("State"), namespace: "test"))
    try await session.openWorkspace(at: root)
    let stale = try WikiOriginalLibrary.prepare(at: root, bytes: Data("stale".utf8), filename: "stale.txt", operationID: UUID())
    let receipt = try await session.executeOriginalImport(p1, idempotencyKey: "approved-first")
    do {
      _ = try await session.executeOriginalImport(stale, idempotencyKey: "approved-stale")
      XCTFail("A changed catalog must require a new prepare")
    } catch {}
    XCTAssertEqual(try WikiOriginalLibrary.operation(at: root, operationID: stale.operationID).state, .notObserved)
    try Data("damaged".utf8).write(to: root.appendingPathComponent(receipt.version.relativePath))
    XCTAssertThrowsError(try WikiOriginalLibrary.operation(at: root, operationID: p1.operationID))
    XCTAssertThrowsError(try WikiOriginalLibrary.prepare(at: root, bytes: Data("first".utf8), filename: "copy.txt", operationID: UUID()))
    try FileManager.default.removeItem(at: root.appendingPathComponent(".folio-originals/catalog.json"))
    XCTAssertThrowsError(try WikiOriginalLibrary.documents(at: root), "A lost catalog must never look like an empty library")
    try await session.close()
  }

  func testMigrationPreservesEqualBytesAsDistinctHistoricalVersions() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }
    let root = base.appendingPathComponent("Sources")
    let id = UUID()
    let bytes = Data("same original bytes\r\n".utf8)
    let first = try WikiOriginalLibrary.prepare(at: root, bytes: bytes, filename: "same.txt", operationID: UUID(), documentID: id, retainedVersion: 1)
    try FolioSession.createWorkspace(at: root, name: "Migration", workspaceID: first.workspaceID)
    let session = FolioSession(configuration: try .init(stateDirectory: base.appendingPathComponent("State"), namespace: "versions"))
    try await session.openWorkspace(at: root)
    _ = try await session.executeOriginalImport(first, idempotencyKey: "approved-migration-version-1")
    let second = try WikiOriginalLibrary.prepare(at: root, bytes: bytes, filename: "same.txt", operationID: UUID(), documentID: id, expectedVersion: 1, retainedVersion: 2)
    let receipt = try await session.executeOriginalImport(second, idempotencyKey: "approved-migration-version-2")
    XCTAssertEqual(receipt.documentID, id)
    XCTAssertEqual(receipt.version.number, 2)
    XCTAssertEqual(try WikiOriginalLibrary.documents(at: root).first?.versions.count, 2)
    XCTAssertEqual(try WikiOriginalLibrary.original(at: root, documentID: id, version: 1), bytes)
    XCTAssertEqual(try WikiOriginalLibrary.original(at: root, documentID: id, version: 2), bytes)
    XCTAssertEqual(first.version.relativePath, second.version.relativePath, "Identical bytes share one retained blob")
    try await session.close()
  }

  func testLargeOriginalIsRetainedWithoutClaimingFullTextIndex() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }
    let root = base.appendingPathComponent("Sources")
    let bytes = Data(repeating: 65, count: 300 * 1024)
    let plan = try WikiOriginalLibrary.prepare(at: root, bytes: bytes, filename: "large.txt", operationID: UUID())
    XCTAssertFalse(plan.version.textIndexed)
    try FolioSession.createWorkspace(at: root, name: "Test", workspaceID: plan.workspaceID)
    let session = FolioSession(configuration: try .init(stateDirectory: base.appendingPathComponent("State"), namespace: "large"))
    try await session.openWorkspace(at: root)
    _ = try await session.executeOriginalImport(plan, idempotencyKey: "large-approval")
    XCTAssertEqual(try WikiOriginalLibrary.original(at: root, documentID: plan.documentID), bytes)
    try await session.close()
  }

  func testLostReceiptIsObservedButIncompleteIntentCannotReplay() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }
    let root = base.appendingPathComponent("Sources")
    let plan = try WikiOriginalLibrary.prepare(at: root, bytes: Data("original".utf8), filename: "raw.txt", operationID: UUID())
    try FolioSession.createWorkspace(at: root, name: "Test", workspaceID: plan.workspaceID)
    let session = FolioSession(configuration: try .init(stateDirectory: base.appendingPathComponent("State"), namespace: "crash"))
    try await session.openWorkspace(at: root)
    let first = try await session.executeOriginalImport(plan, idempotencyKey: "approval-key")
    let folder = root.appendingPathComponent(".folio-originals")
    try FileManager.default.removeItem(at: folder.appendingPathComponent(plan.operationID.uuidString.lowercased() + ".receipt.json"))
    let observed = try WikiOriginalLibrary.operation(at: root, operationID: plan.operationID)
    XCTAssertEqual(observed.state, .committed)
    XCTAssertEqual(observed.receipt?.version, first.version)
    let recovered = try await session.executeOriginalImport(plan, idempotencyKey: "approval-key")
    XCTAssertFalse(recovered.projectionUpdated, "Observation must not invent index evidence or replay the effect")

    let pending = try WikiOriginalLibrary.prepare(at: root, bytes: Data("pending".utf8), filename: "pending.txt", operationID: UUID())
    let firstIntent = folder.appendingPathComponent(plan.operationID.uuidString.lowercased() + ".intent.json")
    var intent = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: firstIntent)) as? [String: Any])
    intent["operationID"] = pending.operationID.uuidString
    intent["documentID"] = pending.documentID.uuidString
    // A valid pending intent without the canonical version cannot authorize another copy.
    try JSONSerialization.data(withJSONObject: intent).write(to: folder.appendingPathComponent(pending.operationID.uuidString.lowercased() + ".intent.json"))
    XCTAssertEqual(try WikiOriginalLibrary.operation(at: root, operationID: pending.operationID).state, .uncertain)
    do {
      _ = try await session.executeOriginalImport(pending, idempotencyKey: "approval-key")
      XCTFail("An incomplete intent must not replay")
    } catch {}
    XCTAssertEqual(try WikiOriginalLibrary.documents(at: root).count, 1)
    try await session.close()
  }
}
