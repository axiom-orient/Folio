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
    tapReady(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "주장 저장")).firstMatch, in: app)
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
    // Management is optional; ordinary lookup has already delivered this claim.
    tapReady(app.buttons["knowledge-options"].firstMatch, in: app)
    tapReady(app.descendants(matching: .any)["knowledge-saved-assertions"].firstMatch, in: app)
    let management = app.navigationBars["저장한 주장"].firstMatch
    XCTAssertTrue(management.waitForExistence(timeout: 10))
    let managedRow = app.otherElements.matching(NSPredicate(format: "identifier BEGINSWITH %@", "assertion-record-"))
      .containing(.staticText, identifier: statement).firstMatch
    XCTAssertTrue(managedRow.waitForExistence(timeout: 25))
    let filter = app.searchFields.firstMatch
    tapReady(filter, in: app)
    let unmatched = "zzzzfolioabsent"
    filter.typeText(unmatched)
    XCTAssertEqual(filter.value as? String, unmatched)
    XCTAssertTrue(app.staticTexts["일치하는 주장이 없습니다"].firstMatch.waitForExistence(timeout: 25))
    XCTAssertFalse(managedRow.exists)
    XCTAssertFalse(app.staticTexts["저장한 주장이 없습니다"].exists,
      "A filtered zero must not claim that the library has no saved knowledge.")
    capture(app, "assertion-management-filtered-empty")
    filter.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: unmatched.count))
    XCTAssertTrue(managedRow.waitForExistence(timeout: 25))
    // iOS 27 presents active search in the keyboard toolbar and hides the
    // navigation bar. End that native search before resuming the reading task.
    tapReady(app.buttons["close"].firstMatch, in: app)
    XCTAssertTrue(management.waitForExistence(timeout: 10))
    let managedSource = managedRow.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "assertion-source-")).firstMatch
    tapReady(managedSource, in: app)
    XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "PDF 1쪽")).firstMatch.waitForExistence(timeout: 15))
    XCTAssertFalse(app.buttons["knowledge-source-save"].exists)
    XCTAssertFalse(app.buttons["knowledge-source-actions"].exists)
    capture(app, "assertion-management-read-only-original")
    let sourceBar = app.navigationBars.matching(NSPredicate(format: "identifier CONTAINS %@", "PDF 1쪽")).firstMatch
    tapReady(sourceBar.buttons["닫기"].firstMatch, in: app)
    tapReady(management.buttons["닫기"].firstMatch, in: app)
    XCTAssertTrue(row.waitForExistence(timeout: 10))
    print("FOLIO_UNIFIED_KNOWLEDGE_UI_PASS")
  }

  func testOriginalConceptLinkReusesIdentityAndKeepsCitationReopeningReadOnly() throws {
    #if !targetEnvironment(simulator)
    throw XCTSkip("Simulator-only review.")
    #endif
    continueAfterFailure = false
    let app = XCUIApplication(bundleIdentifier: "com.axient.Folio")
    app.launch(); try openLibrary(in: app)
    app.buttons["document-list-options"].firstMatch.tap()
    app.buttons["document-search-toggle"].firstMatch.tap()
    let noteSearch = app.textFields["document-search"].firstMatch
    XCTAssertTrue(noteSearch.waitForExistence(timeout: 10)); noteSearch.tap(); noteSearch.typeText("Copper")
    // Library header and note search are mutually exclusive; hand this query off once.
    let search = app.buttons.matching(identifier: "knowledge-search-open")
    XCTAssertEqual(search.count, 1); search.firstMatch.tap()
    let input = app.textFields["knowledge-question"].firstMatch
    XCTAssertTrue(input.waitForExistence(timeout: 10)); XCTAssertEqual(input.value as? String, "Copper")
    // Opening the already submitted question must run it without another Find tap.
    let originals = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "knowledge-source-"))
    XCTAssertTrue(originals.firstMatch.waitForExistence(timeout: 25)); XCTAssertEqual(originals.count, 2)
    let firstID = originals.element(boundBy: 0).identifier
    let secondID = originals.element(boundBy: 1).identifier
    let alphabet = Array("abcdefghijklmnop")
    let canonical = "Copper " + String(UUID().uuidString.prefix(8).map { alphabet[$0.hexDigitValue!] })
    app.buttons[firstID].firstMatch.tap()
    let actions = app.descendants(matching: .any)["knowledge-source-actions"].firstMatch
    openConceptFromSource(in: app)
    let name = app.textFields["concept-name"].firstMatch
    XCTAssertTrue(name.waitForExistence(timeout: 10))
    let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: name)
    XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
    name.tap(); name.typeText(canonical); XCTAssertEqual(name.value as? String, canonical)
    app.buttons["다른 이름·구분"].firstMatch.tap()
    let aliases = app.textFields["concept-aliases"].firstMatch
    XCTAssertTrue(aliases.waitForExistence(timeout: 5)); aliases.tap(); aliases.typeText("Copper")
    app.buttons["concept-save"].firstMatch.tap()
    // The resolved alias carries the stable target; an existing link has nothing to save again.
    tapReady(app.buttons[firstID].firstMatch, in: app)
    openConceptFromSource(in: app)
    XCTAssertTrue(app.staticTexts["이미 연결한 원문입니다."].firstMatch.waitForExistence(timeout: 10))
    XCTAssertFalse(app.textFields["concept-name"].exists)
    XCTAssertFalse(app.buttons["concept-save"].exists)
    capture(app, "ontology-existing-link-no-extra-save")
    let conceptBar = app.navigationBars["용어 연결"].firstMatch
    tapReady(conceptBar.buttons["닫기"].firstMatch, in: app)
    let editorClosed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: conceptBar)
    XCTAssertEqual(XCTWaiter.wait(for: [editorClosed], timeout: 10), .completed)
    // Cancelling a record subtask resumes the same original, without reopening it.
    XCTAssertTrue(actions.waitForExistence(timeout: 10))
    let sourceBar = app.navigationBars.matching(NSPredicate(format: "identifier CONTAINS %@", "PDF 1쪽")).firstMatch
    tapReady(sourceBar.buttons["닫기"].firstMatch, in: app)
    tapReady(app.buttons[secondID].firstMatch, in: app)
    openConceptFromSource(in: app)
    let target = app.descendants(matching: .any)["concept-target"].firstMatch
    XCTAssertTrue(target.waitForExistence(timeout: 10))
    XCTAssertTrue((target.label + " " + String(describing: target.value)).contains(canonical))
    XCTAssertFalse(app.textFields["concept-name"].exists)
    let saveLink = app.buttons["concept-save"].firstMatch
    let canSave = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: saveLink)
    XCTAssertEqual(XCTWaiter.wait(for: [canSave], timeout: 10), .completed)
    capture(app, "ontology-selected-concept-new-source")
    saveLink.tap()
    tapReady(app.buttons[firstID].firstMatch, in: app)
    let saveQuote = app.buttons["knowledge-source-save"].firstMatch
    XCTAssertTrue(saveQuote.waitForExistence(timeout: 10)); saveQuote.tap()
    let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: input)
    XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 20), .completed)
    let citation = app.links.matching(NSPredicate(format: "label CONTAINS %@", "쪽")).firstMatch
    XCTAssertTrue(citation.waitForExistence(timeout: 10)); citation.tap()
    XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "PDF 1쪽")).firstMatch.waitForExistence(timeout: 15))
    XCTAssertFalse(app.buttons["knowledge-source-save"].exists)
    XCTAssertFalse(app.buttons["knowledge-source-actions"].exists)
    capture(app, "ontology-saved-citation-stays-read-only")
    print("FOLIO_ONTOLOGY_FLOW_PASS " + canonical)
  }

  func testSavedClaimInventoryKeepsPartialCoverageVisibleAndDetailsCollapsed() throws {
    #if !targetEnvironment(simulator)
    throw XCTSkip("Simulator-only review.")
    #endif
    continueAfterFailure = false
    let app = XCUIApplication(bundleIdentifier: "com.axient.Folio")
    app.launch(); try openLibrary(in: app)
    tapReady(app.buttons["knowledge-search-open"].firstMatch, in: app)
    let input = app.textFields["knowledge-question"].firstMatch
    XCTAssertTrue(input.waitForExistence(timeout: 10))
    input.tap(); input.typeText("Copper"); app.buttons["knowledge-find"].firstMatch.tap()
    tapReady(app.buttons["knowledge-options"].firstMatch, in: app)
    tapReady(app.descendants(matching: .any)["knowledge-saved-assertions"].firstMatch, in: app)
    let status = app.descendants(matching: .any)
      .matching(NSPredicate(format: "label == %@", "일부 주장을 확인하지 못했습니다.")).firstMatch
    XCTAssertTrue(status.waitForExistence(timeout: 25))
    let records = app.otherElements.matching(NSPredicate(format: "identifier BEGINSWITH %@", "assertion-record-"))
    XCTAssertGreaterThanOrEqual(records.count, 2, "Valid reviewed claims must survive an unreadable record.")
    XCTAssertFalse(app.staticTexts["저장한 주장이 없습니다"].exists)
    let diagnostic = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "release-partial-fixture.md")).firstMatch
    XCTAssertFalse(diagnostic.exists, "Internal paths stay collapsed until requested.")
    capture(app, "partial-claims-details-collapsed")
    tapReady(status, in: app)
    XCTAssertTrue(diagnostic.waitForExistence(timeout: 10))
    capture(app, "partial-claims-requested-diagnostic")
    tapReady(app.navigationBars["저장한 주장"].buttons["닫기"].firstMatch, in: app)
    XCTAssertTrue(app.textFields["knowledge-question"].firstMatch.waitForExistence(timeout: 10))
    print("FOLIO_PARTIAL_CLAIMS_UI_PASS")
  }

  private func openConceptFromSource(in app: XCUIApplication) {
    // iOS 27 exposes SwiftUI Menu as either Button or PopUpButton. Keep the
    // observed accessibility identity and label without assuming the legacy role.
    tapReady(app.descendants(matching: .any)["knowledge-source-actions"].firstMatch, in: app)
    let item = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "용어 연결")).firstMatch
    tapReady(item, in: app)
  }

  private func tapReady(_ element: XCUIElement, in app: XCUIApplication) {
    // Refresh removes the old rows while the current-source reader runs. Never
    // ask XCTest for the hit point of an absent/stale accessibility element.
    XCTAssertTrue(element.waitForExistence(timeout: 25))
    let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true AND enabled == true"), object: element)
    let result = XCTWaiter.wait(for: [ready], timeout: 15)
    if result != .completed { capture(app, "navigation-not-ready"); print(app.debugDescription) }
    XCTAssertEqual(result, .completed, "The presented control must be interactive before one tap.")
    element.tap()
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
