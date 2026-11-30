import XCTest

/// The same isolated synthetic library as the migration check, with no product hooks.
@MainActor final class FolioSimpleKnowledgeFlowTests: XCTestCase {
  func testDirectSearchOriginalAndSingleCitationSave() throws {
    #if !targetEnvironment(simulator)
    throw XCTSkip("Simulator-only review.")
    #endif
    continueAfterFailure = false
    let app = XCUIApplication(bundleIdentifier: "com.axient.Folio")
    app.launch()
    try openLibrary(in: app)
    capture(app, "simplified-library")
    // Library search must reach PDF evidence without first running note search.
    let search = app.buttons["knowledge-search-open"].firstMatch
    XCTAssertTrue(search.exists); search.tap()
    let input = app.textFields["knowledge-question"].firstMatch
    XCTAssertTrue(input.waitForExistence(timeout: 10))
    input.tap(); input.typeText("Copper")
    app.buttons["knowledge-find"].firstMatch.tap()
    let original = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "knowledge-source-")).firstMatch
    XCTAssertTrue(original.waitForExistence(timeout: 25))
    let sourceTitle = original.label.components(separatedBy: " · ")[0]
    XCTAssertFalse(sourceTitle.isEmpty)
    capture(app, "simplified-evidence-results")
    original.tap()
    XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "PDF 1쪽")).firstMatch.waitForExistence(timeout: 15))
    capture(app, "simplified-exact-source")
    let save = app.buttons["knowledge-source-save"].firstMatch
    XCTAssertTrue(save.waitForExistence(timeout: 5)); save.tap()
    let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: input)
    XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 20), .completed)
    let citation = app.links.matching(NSPredicate(format: "label CONTAINS %@", "쪽")).firstMatch
    XCTAssertTrue(citation.waitForExistence(timeout: 10))
    XCTAssertEqual(app.links.matching(NSPredicate(format: "label CONTAINS %@", "쪽")).count, 1,
      "Saving the reviewed source must keep exactly that quotation, not every search result.")
    citation.tap()
    XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "PDF 1쪽")).firstMatch.waitForExistence(timeout: 15))
    XCTAssertFalse(app.buttons["knowledge-source-save"].exists)
    XCTAssertTrue(app.navigationBars.matching(NSPredicate(format: "identifier CONTAINS %@", sourceTitle)).firstMatch.exists,
      "Reopening a saved citation must show the same material name as its search result.")
    capture(app, "simplified-saved-citation-source")
    app.buttons["닫기"].firstMatch.tap()
    app.buttons["BackButton"].firstMatch.tap()
    let book = app.buttons["읽기 자료.pdf"].firstMatch
    XCTAssertTrue(book.waitForExistence(timeout: 10)); book.tap()
    XCTAssertTrue(app.descendants(matching: .any)["document-pdf-reader"].firstMatch.waitForExistence(timeout: 15))
    XCTAssertFalse(app.buttons["document-open-pdf"].exists)
    XCTAssertTrue(app.buttons["knowledge-document-open"].firstMatch.exists)
    capture(app, "simplified-inline-pdf")
    print("FOLIO_SIMPLE_KNOWLEDGE_UI_PASS")
  }

  func testSavedClaimAppearsInTheSameSearchAndOpensItsOriginal() throws {
    #if !targetEnvironment(simulator)
    throw XCTSkip("Simulator-only review.")
    #endif
    continueAfterFailure = false
    let app = XCUIApplication(bundleIdentifier: "com.axient.Folio")
    app.launch()
    try openLibrary(in: app)
    app.buttons["knowledge-search-open"].firstMatch.tap()
    let input = app.textFields["knowledge-question"].firstMatch
    XCTAssertTrue(input.waitForExistence(timeout: 10))
    input.tap(); input.typeText("Copper")
    app.buttons["knowledge-find"].firstMatch.tap()
    let options = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "knowledge-evidence-options-")).firstMatch
    XCTAssertTrue(options.waitForExistence(timeout: 25)); options.tap()
    app.buttons["주장 저장"].firstMatch.tap()
    let field = app.descendants(matching: .any)["assertion-statement"].firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: 10))
    // A unique alphabetic marker must not invent numerical facts absent from the source.
    let alphabet = Array("abcdefghijklmnop")
    let token = String(UUID().uuidString.prefix(8).map { alphabet[$0.hexDigitValue!] })
    let marker = "review " + token + " "
    field.tap(); field.typeText(marker)
    let statement = try XCTUnwrap(field.value as? String)
    XCTAssertTrue(statement.contains(marker), "Read the exact user-visible wording; do not assume the caret position.")
    let save = app.buttons["assertion-save"].firstMatch
    XCTAssertTrue(save.isEnabled); save.tap()
    let row = app.otherElements.matching(NSPredicate(format: "identifier BEGINSWITH %@", "knowledge-assertion-"))
      .containing(.staticText, identifier: statement).firstMatch
    let saved = row.waitForExistence(timeout: 25)
    if !saved {
      capture(app, "claim-save-failure")
      print(app.debugDescription)
    }
    XCTAssertTrue(saved, "An approved claim must appear in the original search. " + app.staticTexts["assertion-message"].firstMatch.label)
    capture(app, "unified-lookup-saved-claim")
    XCTAssertTrue(row.staticTexts[statement].firstMatch.exists)
    let interpretation = row.descendants(matching: .any)["assertion-origin-interpretation"].firstMatch
    XCTAssertTrue(interpretation.exists)
    XCTAssertEqual(interpretation.label, "작성한 해석")
    let source = row.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "assertion-source-")).firstMatch
    XCTAssertTrue(source.exists); source.tap()
    XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "PDF 1쪽")).firstMatch.waitForExistence(timeout: 15))
    XCTAssertTrue(app.buttons["knowledge-source-save"].firstMatch.exists)
    capture(app, "unified-claim-original")
    app.buttons["닫기"].firstMatch.tap()
    XCTAssertTrue(app.staticTexts[statement].firstMatch.waitForExistence(timeout: 10))
    print("FOLIO_UNIFIED_KNOWLEDGE_UI_PASS")
  }

  private func openLibrary(in app: XCUIApplication) throws {
    let picker = app.buttons["library-picker"].firstMatch
    if !picker.waitForExistence(timeout: 3), app.buttons["BackButton"].firstMatch.exists {
      app.buttons["BackButton"].firstMatch.tap()
    }
    XCTAssertTrue(picker.waitForExistence(timeout: 15))
    XCTAssertEqual(picker.value as? String, "OCR 인용 이관 검증")
  }

  private func capture(_ app: XCUIApplication, _ name: String) {
    let attachment = XCTAttachment(screenshot: app.screenshot())
    attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
  }
}
