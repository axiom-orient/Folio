import Foundation
import FolioKnowledge

struct WikiKnowledgeSuggestionSection {
  let blocks: [WikiKnowledgeEvidence]
  let total: Int
  let incomplete: Bool
  var page: WikiPDFKnowledgePage? = nil
  var inputIssue: WikiKnowledgePDFInputIssue? = nil
}

extension WikiWorkspace {
  var knowledgeScopeID: String {
    guard let namespace = managedLocalKnowledgeNamespace else {
      return pathKnowledgeScopeID(localStatePath: receiptDirectory.deletingLastPathComponent().path)
    }
    return SourceDigest.sha256("folio.knowledge.local.v1:\(namespace.uuidString):\(workspaceID.uuidString)")
  }

  private func pathKnowledgeScopeID(localStatePath: String) -> String {
    var scope = [root.path, workspaceID.uuidString, localStatePath]
    if let knowledgeAccountScope { scope.append(knowledgeAccountScope.uuidString) }
    return SourceDigest.sha256((try? JSONEncoder().encode(scope)) ?? Data())
  }

  func acceptsKnowledgeScope(_ id: String) -> Bool {
    id == knowledgeScopeID || id == pathKnowledgeScopeID(localStatePath: requestedLocalStatePath)
      || (managedLocalKnowledgeNamespace != nil
        && id == pathKnowledgeScopeID(localStatePath: receiptDirectory.deletingLastPathComponent().path))
  }

  /// Match the catalog for each retained version. A renamed or edited note
  /// remains independent, even if its text looks like a generated projection.
  private func originalProjections(_ snapshot: WikiSnapshot) throws -> [String: (owner: WikiDocument, markdown: Bool)] {
    guard snapshot.documents.contains(where: { $0.relativePath.hasPrefix("notes/original-") }) else { return [:] }
    let byPath = Dictionary(uniqueKeysWithValues: snapshot.documents.map { ($0.relativePath, $0) })
    var projections: [String: (owner: WikiDocument, markdown: Bool)] = [:]
    for original in try WikiOriginalLibrary.documents(at: root) {
      for version in original.versions {
        guard let note = byPath[version.projectionPath], note.revision == version.projectionSHA256,
          note.id == version.operationID.uuidString.lowercased(),
          note.declarations.contains(where: { $0.origin == .markdownLink && $0.target == "../" + version.relativePath })
        else { continue }
        if let attachment = byPath[version.relativePath], attachment.revision == version.sha256 {
          projections[note.id] = (attachment, true)
        } else {
          // Text-only imports use the generated note. PDF imports use its link, not its placeholder.
          projections[note.id] = (note, version.textIndexed && !version.relativePath.hasSuffix(".pdf"))
        }
      }
    }
    return projections
  }

  /// Only currently admitted notes and PDF links declared by those notes enter the corpus.
  /// Unlinked files and stale scanner records never acquire source authority from a cache.
  public func knowledgeInventory() async throws -> WikiKnowledgeInventory {
    let snapshot = try await refresh()
    try requireKnowledgeAccess()
    let scope = knowledgeScopeID
    var sources: [WikiKnowledgeSource] = []
    let projections = try originalProjections(snapshot)
    var documentScopes: [String: String] = [:]
    var pdfRevisions: [String: String] = [:]
    var diagnostics = snapshot.diagnostics.map { "\($0.path): \($0.reason)" }
    if !snapshot.coverageComplete && diagnostics.isEmpty { diagnostics.append("일부 자료를 읽을 수 없습니다.") }
    for document in snapshot.documents {
      try Task.checkCancellation()
      do {
        let bytes = try knowledgeRead(path: document.relativePath, maximumBytes: 256 * 1024)
        guard SourceDigest.sha256(bytes) == document.revision else { throw WikiError.changedSource }
        if try WikiMarkdownParser.isDerivedKnowledgeNote(bytes: bytes) { continue }
        let projection = projections[document.id]
        documentScopes[document.id] = projection?.owner.id ?? document.id
        if let projection, projection.owner.id != document.id { continue }
        if projection?.markdown ?? (WikiAttachmentImport.unmodifiedPDFPath(in: document) == nil) {
          sources.append(knowledgeSource(document, path: document.relativePath, revision: document.revision,
            kind: .markdown, scope: scope))
        }
        for path in knowledgePDFLinks(document).sorted() {
          try Task.checkCancellation()
          do {
            let revision: String
            if let alreadyRead = pdfRevisions[path] { revision = alreadyRead }
            else {
              revision = SourceDigest.sha256(try knowledgeRead(path: path, maximumBytes: 50 * 1024 * 1024))
              pdfRevisions[path] = revision
            }
            sources.append(knowledgeSource(document, path: path, revision: revision, kind: .pdf, scope: scope))
          } catch is CancellationError { throw CancellationError() }
          catch { diagnostics.append("\(document.title): PDF 원본을 읽을 수 없습니다. \(error.localizedDescription)") }
        }
      } catch is CancellationError { throw CancellationError() }
      catch { diagnostics.append("\(document.title): \(error.localizedDescription)") }
    }
    sources.sort { $0.id < $1.id }
    diagnostics.sort()
    let aliases = documentScopes.filter { $0.key != $0.value }.sorted { $0.key < $1.key }.flatMap { [$0.key, $0.value] }
    let fingerprint = SourceDigest.sha256(try JSONEncoder().encode([[scope], sources.map(\.indexRevision), diagnostics, aliases]))
    try requireKnowledgeAccess()
    return WikiKnowledgeInventory(sources: sources, diagnostics: diagnostics, fingerprint: fingerprint,
      documentScopes: documentScopes)
  }

  public func knowledgeSuggestionSources(documentID: String) async throws -> [WikiKnowledgeSource] {
    let snapshot = try await refresh()
    guard let selected = snapshot.documents.first(where: { $0.id == documentID }) else {
      throw WikiError.changedSource
    }
    let projection = try originalProjections(snapshot)[selected.id]
    let document = projection?.owner ?? selected
    let bytes = try knowledgeRead(path: document.relativePath, maximumBytes: 256 * 1024)
    guard SourceDigest.sha256(bytes) == document.revision else { throw WikiError.changedSource }
    guard try !WikiMarkdownParser.isDerivedKnowledgeNote(bytes: bytes) else { return [] }
    var sources: [WikiKnowledgeSource] = []
    if projection?.markdown ?? (WikiAttachmentImport.unmodifiedPDFPath(in: document) == nil) {
      sources.append(knowledgeSource(document, path: document.relativePath, revision: document.revision,
        kind: .markdown, scope: knowledgeScopeID))
    }
    for path in knowledgePDFLinks(document).sorted() {
      try Task.checkCancellation()
      let revision = SourceDigest.sha256(try knowledgeRead(path: path, maximumBytes: 50 * 1024 * 1024))
      sources.append(knowledgeSource(document, path: path, revision: revision, kind: .pdf, scope: knowledgeScopeID))
    }
    return sources
  }

  /// One page or Markdown section at a time. Advancing a cursor never runs OCR
  /// on a different source or on every page of a large PDF.
  func knowledgeSuggestionBlocks(for source: WikiKnowledgeSource, section index: Int)
    throws -> WikiKnowledgeSuggestionSection
  {
    let (document, bytes) = try knowledgeCurrentSource(source)
    switch source.kind {
    case .markdown:
      guard document.sections.indices.contains(index) else { return .init(blocks: [], total: document.sections.count, incomplete: false) }
      return .init(blocks: try knowledgeMarkdownBlocks(document, section: document.sections[index], source: source),
        total: document.sections.count, incomplete: false)
    case .pdf:
      let count = try WikiPDFExtractor.pageCount(bytes)
      guard (0..<count).contains(index) else { return .init(blocks: [], total: count, incomplete: false) }
      var result = WikiKnowledgeSuggestionSection(blocks: [], total: count, incomplete: true)
      try WikiPDFExtractor.forEachKnowledgePage(bytes, pageIndices: [index], ocr: pdfOCRProfile) { page in
        let original = try knowledgePageBlocks(page, source: source)
        let input = WikiPDFSuggestionQuality.screen(original, on: page)
        result = .init(blocks: input.blocks, total: count,
          incomplete: Self.incompleteKnowledgePage(page) || input.issue != nil, page: page, inputIssue: input.issue)
      }
      return result
    }
  }

  private func knowledgeMarkdownBlocks(_ document: WikiDocument, section: WikiSection, source: WikiKnowledgeSource)
    throws -> [WikiKnowledgeEvidence]
  {
    let reference = WikiEvidenceReference(workspaceID: workspaceID, document: document, section: section)
    return try KnowledgeChunks.split(section.sourceText, baseOffset: section.range.lowerBound,
      baseLine: section.range.startLine).map {
        try knowledgeEvidence(source: source, sourceIndexRevision: source.indexRevision, text: $0.text,
          location: .markdown(reference: reference, range: $0.range))
      }
  }

  private static func incompleteKnowledgePage(_ page: WikiPDFKnowledgePage) -> Bool {
    page.recognitionFailed || page.imageScanIncomplete || (page.native.extraction == .unreadable && page.regions.isEmpty)
  }

  func knowledgePageBlocks(_ page: WikiPDFKnowledgePage, source: WikiKnowledgeSource) throws -> [WikiKnowledgeEvidence] {
    var blocks: [WikiKnowledgeEvidence] = []
    if page.includesNative && page.native.extraction == .textLayer {
      blocks += try knowledgePDFBlocks(page.native, source: source, sourceRevision: source.indexRevision)
    }
    for region in page.regions {
      blocks += try knowledgePDFBlocks(region.page, source: source, sourceRevision: source.indexRevision, region: region.identity)
    }
    return blocks
  }

  /// Rebuildable material only. Every returned quotation is verified again at publication.
  public func knowledgeBlocks(for source: WikiKnowledgeSource) throws -> WikiKnowledgeMaterial {
    let (document, bytes) = try knowledgeCurrentSource(source)
    var evidence: [WikiKnowledgeEvidence] = []
    var unreadable = 0
    var recognitionFailed = false
    switch source.kind {
    case .markdown:
      for section in document.sections {
        evidence += try knowledgeMarkdownBlocks(document, section: section, source: source)
      }
    case .pdf:
      try WikiPDFExtractor.forEachKnowledgePage(bytes, ocr: pdfOCRProfile) { page in
        try Task.checkCancellation()
        recognitionFailed = recognitionFailed || page.recognitionFailed
        if Self.incompleteKnowledgePage(page) { unreadable += 1 }
        evidence += try knowledgePageBlocks(page, source: source)
      }
    }
    try requireKnowledgeAccess()
    return WikiKnowledgeMaterial(evidence: evidence, unreadablePages: unreadable, recognitionFailed: recognitionFailed)
  }

  func knowledgePDFBlocks(_ page: WikiPDFPage, source: WikiKnowledgeSource, sourceRevision: String,
    region: WikiPDFEvidenceRegion? = nil) throws -> [WikiKnowledgeEvidence] {
    let pageRevision = SourceDigest.sha256(page.text)
    return try KnowledgeChunks.split(page.text).map { chunk in
      let bounds = KnowledgeChunks.bounds(chunk.range, on: page, overlapping: region != nil)
      guard region == nil || !bounds.isEmpty else { throw WikiError.changedSource }
      return try knowledgeEvidence(source: source, sourceIndexRevision: sourceRevision, text: chunk.text,
        location: .pdf(pageIndex: page.pageIndex, label: page.label, range: chunk.range,
          pageSHA256: pageRevision, bounds: bounds), pdfRegion: region)
    }
  }

  /// The original is the authority, including the owner note's current attachment link.
  /// A self-consistent forged cache quote/hash is insufficient to pass this method.
  public func readKnowledgeEvidence(_ evidence: WikiKnowledgeEvidence) throws -> String {
    try readKnowledgeEvidence([evidence])[0]
  }

  /// Preserves request order. Each source is read once, and each requested PDF
  /// page is extracted once per required OCR profile. Files are checked in sequence.
  public func readKnowledgeEvidence(_ evidence: [WikiKnowledgeEvidence]) throws -> [String] {
    try requireKnowledgeAccess()
    guard evidence.count <= 1000 else {
      throw WikiError.invalidSource("Knowledge evidence batches accept at most 1,000 references.")
    }
    let sources = Dictionary(grouping: evidence.indices, by: { evidence[$0].source.indexRevision })
    var result = [String](repeating: "", count: evidence.count)
    for (sourceIndexRevision, offsets) in sources.sorted(by: { $0.value[0] < $1.value[0] }) {
      let source = evidence[offsets[0]].source
      let (document, bytes) = try knowledgeCurrentSource(source)
      switch source.kind {
      case .markdown:
        for offset in offsets {
          result[offset] = try knowledgeVerifiedMarkdownText(evidence[offset], document: document,
            bytes: bytes, sourceIndexRevision: sourceIndexRevision)
        }
      case .pdf:
        // Stored quotations select their own recognizer. Changing the search
        // provider never reinterprets an older quotation through a new model.
        var groups: [String: (profile: WikiPDFOCRProfile, offsets: [Int])] = [:]
        for offset in offsets {
          guard case .pdf = evidence[offset].location else { throw WikiError.changedSource }
          let profile = try knowledgeOCRProfile(for: evidence[offset].pdfRegion)
          groups[profile.identifier, default: (profile: profile, offsets: [])].offsets.append(offset)
        }
        for group in groups.values.sorted(by: { $0.offsets[0] < $1.offsets[0] }) {
          var byPage: [Int: [Int]] = [:]
          var enhanced = Set<Int>()
          var mixedImages: [Int: Set<Int>] = [:]
          for offset in group.offsets {
            guard case .pdf(let pageIndex, _, _, _, _) = evidence[offset].location else { throw WikiError.changedSource }
            byPage[pageIndex, default: []].append(offset)
            if evidence[offset].pdfRegion != nil { enhanced.insert(pageIndex) }
            if let image = evidence[offset].pdfRegion?.imageIndex { mixedImages[pageIndex, default: []].insert(image) }
          }
          try WikiPDFExtractor.forEachKnowledgePage(bytes, pageIndices: Set(byPage.keys), enhancedPages: enhanced,
            mixedImageIndices: mixedImages, ocr: group.profile) { page in
            let pageBytes = Data(page.native.text.utf8)
            let pageRevision = SourceDigest.sha256(pageBytes)
            for offset in byPage[page.native.pageIndex] ?? [] {
              result[offset] = try knowledgeVerifiedPDFText(evidence[offset], page: page,
                nativeBytes: pageBytes, nativeRevision: pageRevision, sourceIndexRevision: sourceIndexRevision)
            }
          }
        }
      }
    }
    try requireKnowledgeAccess()
    return result
  }

  /// Narrows a block from this invocation's extraction of the current original.
  /// The caller rechecks its revision after awaiting the model. Review and
  /// publication still use the strict reader on the saved evidence.
  func knowledgeSuggestionQuote(_ quote: String, in block: WikiKnowledgeEvidence, page: WikiPDFKnowledgePage?)
    throws -> WikiKnowledgeEvidence?
  {
    let range: WikiSourceRange
    switch block.location {
    case .markdown(_, let value), .pdf(_, _, let value, _, _): range = value
    }
    guard let span = try? KnowledgeChunks.quote(quote, in: block.text, range: range) else { return nil }
    let location: WikiKnowledgeLocation
    switch block.location {
    case .markdown(let reference, _):
      location = .markdown(reference: reference, range: span)
    case .pdf(let index, let label, _, let hash, _):
      guard let page else { throw WikiError.changedSource }
      let representation = try page.representation(for: block.pdfRegion)
      let bounds = KnowledgeChunks.bounds(span, on: representation, overlapping: block.pdfRegion != nil)
      guard block.pdfRegion == nil || !bounds.isEmpty else { return nil }
      location = .pdf(pageIndex: index, label: label, range: span, pageSHA256: hash, bounds: bounds)
    }
    return try knowledgeEvidence(source: block.source, sourceIndexRevision: block.source.indexRevision,
      text: quote, location: location, pdfRegion: block.pdfRegion)
  }

  /// The reader displays the same admitted revision that provided the quotation.
  package func previewKnowledgeMarkdown(_ evidence: WikiKnowledgeEvidence) throws -> WikiDocument {
    guard evidence.source.kind == .markdown else { throw WikiError.invalidSource("Markdown 근거가 아닙니다.") }
    let (document, bytes) = try knowledgeCurrentSource(evidence.source)
    _ = try knowledgeVerifiedMarkdownText(evidence, document: document,
      bytes: bytes, sourceIndexRevision: evidence.source.indexRevision)
    try requireKnowledgeAccess()
    return document
  }

  public func previewKnowledgePDF(_ evidence: WikiKnowledgeEvidence) throws -> WikiKnowledgePDFPreview {
    guard case .pdf(let pageIndex, let label, _, _, let bounds) = evidence.location,
      evidence.source.kind == .pdf else { throw WikiError.invalidSource("PDF 근거가 아닙니다.") }
    let (_, bytes) = try knowledgeCurrentSource(evidence.source)
    let profile = try knowledgeOCRProfile(for: evidence.pdfRegion)
    let mixedImages: [Int: Set<Int>] = evidence.pdfRegion?.imageIndex.map { [pageIndex: [$0]] } ?? [:]
    try WikiPDFExtractor.forEachKnowledgePage(bytes, pageIndices: [pageIndex],
      enhancedPages: evidence.pdfRegion == nil ? [] : [pageIndex], mixedImageIndices: mixedImages, ocr: profile) { page in
        let native = Data(page.native.text.utf8)
        _ = try knowledgeVerifiedPDFText(evidence, page: page, nativeBytes: native,
          nativeRevision: SourceDigest.sha256(native), sourceIndexRevision: evidence.source.indexRevision)
      }
    try requireKnowledgeAccess()
    return WikiKnowledgePDFPreview(data: bytes, pageIndex: pageIndex, label: label, bounds: bounds,
      usesOCR: evidence.pdfRegion?.kind == .ocrUnreviewed)
  }

  private func knowledgeOCRProfile(for region: WikiPDFEvidenceRegion?) throws -> WikiPDFOCRProfile {
    guard let region else { return .apple }
    if region.kind == .layout {
      guard region.producer == WikiPDFExtractor.identifier + ".layout.v1" else {
        throw WikiError.unavailable("이 인용을 읽는 추출 방식을 사용할 수 없습니다.")
      }
      return .apple
    }
    if WikiPDFOCRProfile.apple.accepts(region) { return .apple }
    guard pdfOCRProfile.accepts(region) else {
      throw WikiError.unavailable("이 인용을 읽는 OCR을 사용할 수 없습니다.")
    }
    return pdfOCRProfile
  }

  /// An ordinary Markdown link keeps its existing attachment preview. A saved
  /// quotation must resolve against the recorded evidence before opening a page.
  package func previewSavedKnowledgePDF(notePath: String, noteRevision: String,
    attachmentPath: String, pageIndex: Int, evidenceID: String? = nil
  ) throws -> WikiKnowledgePDFPreview? {
    guard let saved = try savedKnowledgeEvidence(notePath: notePath, noteRevision: noteRevision) else {
      if evidenceID != nil { throw WikiError.changedSource }
      return nil
    }
    let matches = saved.filter { evidence in
      guard evidence.source.kind == .pdf, evidence.source.relativePath.utf8.elementsEqual(attachmentPath.utf8),
        case .pdf(let index, _, _, _, _) = evidence.location else { return false }
      return index == pageIndex && (evidenceID.map { evidence.id == $0 } ?? (evidence.pdfRegion == nil))
    }
    guard let first = matches.first else { throw WikiError.changedSource }
    let preview = try previewKnowledgePDF(first)
    if evidenceID != nil || matches.count == 1 { return preview }
    // A page-only link is shared by several quotations on that page.
    return WikiKnowledgePDFPreview(data: preview.data, pageIndex: preview.pageIndex, label: preview.label, bounds: [])
  }

  /// An older, fragmentless link opens only when it identifies one recorded quotation.
  package func previewSavedKnowledgeMarkdown(notePath: String, noteRevision: String, sourcePath: String,
    fragment: String?
  ) throws -> (document: WikiDocument, sectionID: String, location: String)? {
    guard fragment?.hasPrefix(WikiKnowledgeLocation.markdownCitationPrefix) ?? true else { return nil }
    let saved = try savedKnowledgeEvidence(notePath: notePath, noteRevision: noteRevision) ?? []
    let matches = saved.filter { evidence in
      evidence.source.kind == .markdown && evidence.source.relativePath.utf8.elementsEqual(sourcePath.utf8)
        && (fragment == nil || evidence.location.savedCitationFragment == fragment)
    }
    guard let evidence = matches.first else {
      if fragment == nil { return nil }
      throw WikiError.changedSource
    }
    guard let reference = evidence.markdownReference, matches.allSatisfy({ $0.id == evidence.id }) else {
      throw WikiError.changedSource
    }
    return (try previewKnowledgeMarkdown(evidence), reference.sectionID, evidence.displayLocation)
  }

  func savedKnowledgeEvidence(notePath: String, noteRevision: String) throws -> [WikiKnowledgeEvidence]? {
    try requireKnowledgeAccess()
    let note = try knowledgeRead(path: notePath, maximumBytes: 256 * 1024)
    guard SourceDigest.sha256(note) == noteRevision else { throw WikiError.changedSource }
    let ontology = try WikiOntologyRecord.read(bytes: note)
    if let ontology {
      guard try WikiMarkdownParser.isDerivedKnowledgeNote(bytes: note),
        try WikiMarkdownParser.document(relativePath: notePath, bytes: note).stableID == ontology.recordID else {
        throw WikiError.changedSource
      }
      let evidence = try WikiKnowledgeRecordPayload.decode(ontology).evidence
      // If both formats are present they must identify the same exact quotations.
      if let legacy = try WikiMarkdownParser.knowledgeNoteProvenance(bytes: note, required: false) {
        guard try Self.savedLegacyEvidence(legacy) == evidence else { throw WikiError.changedSource }
      }
      return evidence
    }
    guard let data = try WikiMarkdownParser.knowledgeNoteProvenance(bytes: note) else { return nil }
    return try Self.savedLegacyEvidence(data)
  }

  private static func savedLegacyEvidence(_ data: Data) throws -> [WikiKnowledgeEvidence] {
    struct SavedEvidence: Decodable {
      struct Entry: Decodable { let evidence: WikiKnowledgeEvidence }
      let version: Int
      let evidence: [Entry]
    }
    let saved = try JSONDecoder().decode(SavedEvidence.self, from: data)
    guard saved.version == 1 else { throw WikiError.changedSource }
    return saved.evidence.map(\.evidence)
  }

  private func knowledgeVerifiedMarkdownText(_ evidence: WikiKnowledgeEvidence, document: WikiDocument,
    bytes: Data, sourceIndexRevision: String
  ) throws -> String {
    guard evidence.pdfRegion == nil, case .markdown(let reference, let range) = evidence.location,
      let section = document.sections.first(where: { $0.id == reference.sectionID }),
      reference == WikiEvidenceReference(workspaceID: workspaceID, document: document, section: section),
      range.lowerBound >= section.range.lowerBound, range.upperBound <= section.range.upperBound else {
      throw WikiError.changedSource
    }
    let actual = try KnowledgeChunks.text(range, bytes: bytes)
    return try knowledgeVerifiedText(evidence, actual: actual, sourceIndexRevision: sourceIndexRevision)
  }

  private func knowledgeVerifiedPDFText(_ evidence: WikiKnowledgeEvidence, page: WikiPDFKnowledgePage,
    nativeBytes: Data, nativeRevision: String, sourceIndexRevision: String
  ) throws -> String {
    let representation = try page.representation(for: evidence.pdfRegion)
    let pageBytes: Data
    let pageRevision: String
    if evidence.pdfRegion != nil {
      pageBytes = Data(representation.text.utf8)
      pageRevision = SourceDigest.sha256(pageBytes)
    } else {
      pageBytes = nativeBytes
      pageRevision = nativeRevision
    }
    guard case .pdf(let index, let label, let range, let hash, let bounds) = evidence.location,
      index == representation.pageIndex, representation.label.utf8.elementsEqual(label.utf8), pageRevision == hash,
      evidence.pdfRegion == nil || !bounds.isEmpty,
      bounds == KnowledgeChunks.bounds(range, on: representation, overlapping: evidence.pdfRegion != nil) else {
      throw WikiError.changedSource
    }
    let actual = try KnowledgeChunks.text(range, bytes: pageBytes)
    return try knowledgeVerifiedText(evidence, actual: actual, sourceIndexRevision: sourceIndexRevision)
  }

  private func knowledgeVerifiedText(_ evidence: WikiKnowledgeEvidence, actual: String,
    sourceIndexRevision: String
  ) throws -> String {
    try Task.checkCancellation()
    guard actual.utf8.elementsEqual(evidence.text.utf8), !actual.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      try knowledgeEvidence(source: evidence.source, sourceIndexRevision: sourceIndexRevision,
        text: actual, location: evidence.location, pdfRegion: evidence.pdfRegion).id == evidence.id else {
      throw WikiError.changedSource
    }
    return actual
  }

  func knowledgeCurrentSource(_ source: WikiKnowledgeSource) throws -> (WikiDocument, Data) {
    try requireKnowledgeAccess()
    // Previously saved evidence remains usable at exactly its original paths.
    guard acceptsKnowledgeScope(source.scopeID) else { throw WikiError.changedSource }
    let ownerBytes = try knowledgeRead(path: source.documentPath, maximumBytes: 256 * 1024)
    guard try WikiMarkdownParser.isDerivedKnowledgeNote(bytes: ownerBytes) == false else { throw WikiError.changedSource }
    let document = try WikiMarkdownParser.document(relativePath: source.documentPath, bytes: ownerBytes)
    guard source.documentID == document.id, source.documentRevision == document.revision else { throw WikiError.changedSource }
    let bytes: Data
    switch source.kind {
    case .markdown:
      guard source.relativePath == document.relativePath else { throw WikiError.changedSource }
      bytes = ownerBytes
    case .pdf:
      guard knowledgePDFLinks(document).contains(source.relativePath) else { throw WikiError.changedSource }
      bytes = try knowledgeRead(path: source.relativePath, maximumBytes: 50 * 1024 * 1024)
    }
    let revision = source.kind == .markdown ? document.revision : SourceDigest.sha256(bytes)
    let current = knowledgeSource(document, path: source.relativePath, revision: revision,
      kind: source.kind, scope: source.scopeID)
    guard current.indexRevision == source.indexRevision else {
      throw WikiError.changedSource
    }
    return (document, bytes)
  }

  func requireKnowledgeAccess() throws {
    try Task.checkCancellation()
    try requireOpen()
    guard NSFileVersion.unresolvedConflictVersionsOfItem(at: root.appendingPathComponent("_workspace.md"))?.isEmpty != false else {
      throw WikiError.conflict("_workspace.md")
    }
  }

  func knowledgeRead(path: String, maximumBytes: Int) throws -> Data {
    let path = try WikiPath.validate(path)
    let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
    guard (path != "_workspace.md" && path != "_ontology.md" && ["md", "markdown"].contains(ext))
      || (path.hasPrefix("attachments/") && ext == "pdf") else {
      throw WikiError.invalidPath(path)
    }
    guard NSFileVersion.unresolvedConflictVersionsOfItem(at: root.appendingPathComponent(path))?.isEmpty != false else {
      throw WikiError.conflict(path)
    }
    return try CoordinatedFiles.read(root: root, path: path, maximumBytes: maximumBytes)
  }

  private func knowledgePDFLinks(_ document: WikiDocument) -> Set<String> {
    Set(document.declarations.compactMap { declaration in
      guard declaration.origin == .markdownLink,
        let path = WikiPath.resolveLink(declaration.target, from: document.relativePath), path.hasPrefix("attachments/"),
        URL(fileURLWithPath: path).pathExtension.lowercased() == "pdf" else { return nil }
      return path
    })
  }

  private func knowledgeSource(_ document: WikiDocument, path: String, revision: String,
    kind: WikiKnowledgeSource.Kind, scope: String) -> WikiKnowledgeSource {
    let id = SourceDigest.sha256((try? JSONEncoder().encode([scope, document.id, path, kind.rawValue])) ?? Data())
    let title: String
    if kind == .pdf {
      let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
      let suffix = name.dropFirst(36)
      if UUID(uuidString: String(name.prefix(36))) != nil, suffix.first == "-", suffix.count > 1 {
        title = String(suffix.dropFirst())
      } else { title = name }
    } else { title = document.title }
    return WikiKnowledgeSource(id: id, scopeID: scope, title: title, relativePath: path,
      documentID: document.id, documentPath: document.relativePath, documentRevision: document.revision,
      revision: revision, kind: kind)
  }

  func knowledgeEvidence(source: WikiKnowledgeSource, sourceIndexRevision: String, text: String,
    location: WikiKnowledgeLocation, pdfRegion: WikiPDFEvidenceRegion? = nil) throws -> WikiKnowledgeEvidence {
    let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
    var identity = Data(sourceIndexRevision.utf8)
    identity.append(try encoder.encode(location))
    if let pdfRegion { identity.append(try encoder.encode(pdfRegion)) }
    identity.append(contentsOf: text.utf8)
    return WikiKnowledgeEvidence(id: SourceDigest.sha256(identity), text: text, source: source,
      location: location, pdfRegion: pdfRegion)
  }
}

extension WikiKnowledgeLocation {
  package static let markdownCitationPrefix = "folio-quote="

  package var savedCitationFragment: String {
    switch self {
    case .markdown(_, let range): Self.markdownCitationPrefix + "\(range.lowerBound)-\(range.upperBound)"
    case .pdf(let pageIndex, _, _, _, _): "page=\(pageIndex + 1)"
    }
  }
}

extension WikiKnowledgeEvidence {
  /// One formatter for saved quotation notes and Concept records, including nested note paths.
  package func savedCitationMarkdown(from notePath: String) throws -> String {
    let path = try WikiPath.validate(notePath)
    guard path.hasPrefix("notes/") else { throw WikiError.invalidPath(path) }
    let label = WikiMarkdownEditor.literalInline(source.title + " · " + displayLocation)
    let parentDepth = path.split(separator: "/").count - 1
    let relative = String(repeating: "../", count: max(0, parentDepth - 1))
      + (try WikiPath.linkFromNotesDirectory(to: source.relativePath))
    var fragment = location.savedCitationFragment
    if pdfRegion != nil { fragment += "&folio-quote=" + id }
    let quote = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
      .map { "> " + WikiMarkdownEditor.literalInline(String($0)) }.joined(separator: "\n")
    return "## [" + label + "](" + relative + "#" + fragment + ")\n\n" + quote
  }
}

/// Byte-preserving chunks; no Unicode normalization, silent clipping or fabricated overlap.
private enum KnowledgeChunks {
  struct Chunk { let text: String; let range: WikiSourceRange }
  static func split(_ text: String, baseOffset: Int = 0, baseLine: Int = 1) throws -> [Chunk] {
    var output: [Chunk] = []
    var pending = ""; var offset = baseOffset; var line = baseLine
    func append() {
      let nextLine = line + lineBreakCount(pending.utf8)
      if !pending.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        output.append(Chunk(text: pending, range: WikiSourceRange(lowerBound: offset,
          upperBound: offset + pending.utf8.count, startLine: line, endLine: nextLine - trailingBreak(pending))))
      }
      offset += pending.utf8.count; line = nextLine; pending = ""
    }
    for character in text {
      try Task.checkCancellation()
      let next = String(character)
      if pending.utf8.count + next.utf8.count > 1200 { append() }
      // A single malicious grapheme may itself be enormous. Preserve it as one
      // explicit storage-limit error rather than dropping original bytes.
      pending += next
      if pending.utf8.count >= 800 && (character.isWhitespace || character == "." || character == "。") { append() }
    }
    append()
    return output
  }
  static func quote(_ quote: String, in text: String, range: WikiSourceRange) throws -> WikiSourceRange {
    let bytes = Data(text.utf8), quoted = Data(quote.utf8)
    guard !quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      let match = bytes.range(of: quoted),
      bytes.range(of: quoted, in: (match.lowerBound + 1)..<bytes.endIndex) == nil else {
      throw WikiError.invalidSource("인용이 원문 블록에서 한 곳에 정확히 대응하지 않습니다.")
    }
    let line = range.startLine + lineBreakCount(bytes.prefix(match.lowerBound))
    return WikiSourceRange(lowerBound: range.lowerBound + match.lowerBound, upperBound: range.lowerBound + match.upperBound,
      startLine: line, endLine: line + lineBreakCount(quote.utf8) - trailingBreak(quote))
  }

  static func text(_ range: WikiSourceRange, bytes: Data) throws -> String {
    let slice = try range.extract(from: bytes)
    let text = String(decoding: slice, as: UTF8.self)
    guard slice.elementsEqual(text.utf8) else {
      throw WikiError.invalidSource("원문 구간이 올바른 UTF-8이 아닙니다.")
    }
    let start = 1 + lineBreakCount(bytes.prefix(range.lowerBound))
    guard start == range.startLine, range.endLine == start + lineBreakCount(text.utf8) - trailingBreak(text) else {
      throw WikiError.changedSource
    }
    return text
  }
  private static func trailingBreak(_ text: String) -> Int {
    text.utf8.last == 10 || text.utf8.last == 13 ? 1 : 0
  }
  private static func lineBreakCount(_ bytes: some Sequence<UInt8>) -> Int {
    var count = 0; var previousWasCR = false
    for byte in bytes {
      if byte == 13 || (byte == 10 && !previousWasCR) { count += 1 }
      previousWasCR = byte == 13
    }
    return count
  }
  static func bounds(_ range: WikiSourceRange, on page: WikiPDFPage, overlapping: Bool = false) -> [WikiPDFBounds] {
    page.regions.compactMap { region in
      guard let location = region.byteRange else { return nil }
      let matches = overlapping ? location.lowerBound < range.upperBound && location.upperBound > range.lowerBound
        : location.lowerBound >= range.lowerBound && location.upperBound <= range.upperBound
      guard matches else { return nil }
      return region.bounds
    }
  }
}
