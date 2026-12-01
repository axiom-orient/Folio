import XCTest

/// Actual native screens over the fresh synthetic library created by the setup test.
/// No physical device, application test hook, OCR failure retry or source reset.
@MainActor final class FolioOCRCitationMigrationUITests: XCTestCase {
  func testCompareApproveAndReopenAfterRelaunch() throws {
    #if !targetEnvironment(simulator)
    throw XCTSkip("This check is Simulator-only.")
    #endif
    continueAfterFailure = false
    let app = XCUIApplication(bundleIdentifier: "com.axient.Folio")
    app.launch()
    try openLegacy(in: app)
    app.links.matching(NSPredicate(format: "label CONTAINS %@", "표 원문")).firstMatch.tap()
    XCTAssertTrue(app.staticTexts["기존 인용 대조"].firstMatch.waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["Copper\n41\nW/(m K)"].firstMatch.exists)
    capture(app, "legacy-stored-original-position")
    let approve = app.buttons["approve-ocr-migration"].firstMatch
    XCTAssertTrue(approve.waitForExistence(timeout: 25))
    XCTAssertFalse(app.buttons["compare-ocr-migration"].firstMatch.exists,
      "Opening the admitted legacy citation prepares a read-only comparison without a second start action.")
    XCTAssertTrue(approve.isEnabled)
    XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Copper\n42\nW/(m K)")).firstMatch.exists)
    app.buttons["기존 위치"].firstMatch.tap()
    app.buttons["새 인용 위치"].firstMatch.tap()
    capture(app, "new-ocr-comparison-before-approval")
    approve.tap()
    XCTAssertTrue(app.staticTexts["이관한 인용"].firstMatch.waitForExistence(timeout: 25))
    waitForOriginalReady(in: app)
    XCTAssertTrue(app.staticTexts["이관했습니다. 기존 인용과 기록은 그대로 보존했습니다."].firstMatch.exists)
    XCTAssertTrue(app.staticTexts["Copper\n42\nW/(m K)"].firstMatch.exists)
    capture(app, "approved-new-original-position")
    app.buttons["닫기"].firstMatch.tap()
    app.terminate(); app.launch()
    try openLegacy(in: app)
    app.links.matching(NSPredicate(format: "label CONTAINS %@", "표 원문")).firstMatch.tap()
    XCTAssertTrue(app.staticTexts["이관한 인용"].firstMatch.waitForExistence(timeout: 25))
    waitForOriginalReady(in: app)
    XCTAssertFalse(app.buttons["compare-ocr-migration"].firstMatch.exists)
    XCTAssertTrue(app.staticTexts["Copper\n41\nW/(m K)"].firstMatch.exists)
    XCTAssertTrue(app.staticTexts["Copper\n42\nW/(m K)"].firstMatch.exists)
    capture(app, "saved-migration-reopened-after-relaunch")
    print("FOLIO_OCR_MIGRATION_NATIVE_UI_PASS")
  }

  private func openLegacy(in app: XCUIApplication) throws {
    let row = app.buttons["이전에 저장한 인용"].firstMatch
    if !row.waitForExistence(timeout: 3), app.buttons["BackButton"].firstMatch.exists {
      app.buttons["BackButton"].firstMatch.tap()
    }
    let picker = app.buttons["library-picker"].firstMatch
    XCTAssertTrue(picker.waitForExistence(timeout: 15))
    if let raw = ProcessInfo.processInfo.environment["FOLIO_REVIEW_WORKSPACE_ID"] {
      let id = try XCTUnwrap(UUID(uuidString: raw))
      picker.tap()
      let target = app.buttons["folio-library.local." + id.uuidString.lowercased()].firstMatch
      XCTAssertTrue(target.waitForExistence(timeout: 10)); target.tap()
      if !picker.waitForExistence(timeout: 3), app.buttons["BackButton"].firstMatch.exists {
        app.buttons["BackButton"].firstMatch.tap()
      }
      XCTAssertTrue(picker.waitForExistence(timeout: 15))
      print("FOLIO_SELECTED_REVIEW_LIBRARY " + id.uuidString.lowercased())
    }
    XCTAssertEqual(picker.value as? String, "OCR 인용 이관 검증", "Use only the isolated migration library.")
    XCTAssertTrue(row.waitForExistence(timeout: 10)); row.tap()
    XCTAssertTrue(app.links.matching(NSPredicate(format: "label CONTAINS %@", "표 원문")).firstMatch.waitForExistence(timeout: 10))
  }

  private func capture(_ app: XCUIApplication, _ name: String) {
    let attachment = XCTAttachment(screenshot: app.screenshot())
    attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
  }

  private func waitForOriginalReady(in app: XCUIApplication) {
    let close = app.buttons["닫기"].firstMatch
    let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: close)
    XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 25), .completed)
    XCTAssertTrue(app.buttons["새 인용 위치"].firstMatch.exists)
    XCTAssertFalse(app.staticTexts["원문과 저장 상태 확인 중…"].firstMatch.exists)
  }
}
