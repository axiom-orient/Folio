import FolioOntology
import FolioKnowledge
import Foundation
import OSLog

public struct WikiKnowledgeSuggestionInput: Encodable, Sendable {
  public struct Block: Encodable, Sendable {
    public let key: Int
    public let text: String
  }
  public let blocks: [Block]
  public let predicates: [PredicateDefinition]
  public let sourceKind: WikiKnowledgeSource.Kind
}

public protocol WikiKnowledgeSuggestionProvider: Sendable {
  var identifier: String { get }
  /// The workspace bounds the requested batch size by block count and UTF-8 bytes.
  var maximumBlocksPerRequest: Int { get }
  func checkAvailability() throws
  func extract(_ input: WikiKnowledgeSuggestionInput) async throws -> WikiKnowledgeSuggestionOutput
}

public extension WikiKnowledgeSuggestionProvider {
  var maximumBlocksPerRequest: Int { 2 }
  func checkAvailability() throws {}
}

public struct WikiKnowledgeSuggestionOutput: Codable, Sendable {
  /// A standalone statement from the same block as the proposed concept.
  public struct Claim: Codable, Sendable {
    public let quote: String
    public let polarity: AssertionPolarity
    public let conditions: [String]

    public init(quote: String, polarity: AssertionPolarity = .unspecified, conditions: [String] = []) {
      self.quote = quote; self.polarity = polarity; self.conditions = conditions
    }
  }

  public struct Concept: Codable, Sendable {
    public let key: Int
    public let name: String
    public let kind: ConceptKind
    public let block: Int
    public let quote: String
    public let claim: Claim?

    public init(key: Int, name: String, kind: ConceptKind, block: Int, quote: String, claim: Claim? = nil) {
      self.key = key; self.name = name; self.kind = kind; self.block = block; self.quote = quote
      self.claim = claim
    }
  }
  public struct Relation: Codable, Sendable {
    public let subject: Int
    public let object: Int
    public let predicate: String
    public let definition: String?
    public let polarity: AssertionPolarity
    public let conditions: [String]
    public let block: Int
    public let quote: String

    public init(subject: Int, object: Int, predicate: String, definition: String? = nil,
      polarity: AssertionPolarity, conditions: [String] = [], block: Int, quote: String
    ) {
      self.subject = subject; self.object = object; self.predicate = predicate; self.definition = definition
      self.polarity = polarity; self.conditions = conditions; self.block = block; self.quote = quote
    }
  }

  public let concepts: [Concept]
  public let relations: [Relation]
  public init(concepts: [Concept], relations: [Relation]) {
    self.concepts = concepts; self.relations = relations
  }
}

public struct WikiKnowledgeSuggestion: Codable, Sendable, Identifiable {
  public let id: String
  public let evidence: WikiKnowledgeEvidence
  public let provenance: KnowledgeProvenance
  public var state: State { recordID != nil ? .accepted : rejected ? .rejected : .reviewable }
  public enum State: Sendable { case reviewable, accepted, rejected }

  public struct Concept: Codable, Sendable {
    public let name: String
    public let kind: ConceptKind
  }
  public struct Claim: Codable, Sendable {
    /// Suggestion ID of the concept selected for this statement.
    public let subject: String
    public let polarity: AssertionPolarity
    public let conditions: [String]
  }
  public struct Relation: Codable, Sendable {
    public let subject: String
    public let object: String
    public let predicate: PredicateDefinition
    public let polarity: AssertionPolarity
    public let conditions: [String]
  }
  public let concept: Concept?
  public let claim: Claim?
  public let relation: Relation?
  public internal(set) var recordID: String?
  /// Narrow a proposal only when every active constraint agrees on one kind.
  public func proposedKind(in candidates: [Self]) -> ConceptKind {
    var possible = ConceptKind.allCases
    for candidate in candidates where candidate.state != .rejected {
      guard let relation = candidate.relation else { continue }
      if relation.subject == id {
        possible.removeAll { !relation.predicate.subjectKinds.contains(.init($0)) }
      }
      if relation.object == id {
        possible.removeAll { !relation.predicate.objectKinds.contains(.init($0)) }
      }
    }
    return possible.count == 1 ? possible[0] : concept?.kind ?? .concept
  }

  var rejected = false
  var pending: Pending?

  struct Pending: Codable, Sendable {
    let recordID: String
    let relativePath: String
    let isNew: Bool
    let operationID: UUID
    let profileOperationID: UUID?
  }
}

public struct WikiKnowledgePDFInputIssue: Codable, Sendable, Identifiable {
  public enum Reason: String, Codable, Sendable { case noText, recognitionFailed, insufficientQuality }

  public var id: Int { pageIndex }
  public let pageIndex: Int
  public let reason: Reason
  public let excludedBlocks: Int
  public let hasUsableInput: Bool
}

public struct WikiKnowledgeSuggestionReview: Sendable {
  public let source: WikiKnowledgeSource
  public let candidates: [WikiKnowledgeSuggestion]
  public let finished: Bool
  public let incomplete: Bool
  public let processedSections: Int
  public let totalSections: Int
  public let pdfInputIssues: [WikiKnowledgePDFInputIssue]
}

struct WikiKnowledgeSuggestionRun: Codable {
  var version = 2
  let sourceRevision: String
  var candidates: [WikiKnowledgeSuggestion] = []
  var section = 0
  var offset = 0
  var sectionFingerprint: String?
  var total = 0
  var finished = false
  var incomplete = false
  var pdfInputIssues: [WikiKnowledgePDFInputIssue]?
}

extension WikiWorkspace {
  public func knowledgeSuggestionReview(for source: WikiKnowledgeSource) throws -> WikiKnowledgeSuggestionReview {
    _ = try knowledgeCurrentSource(source)
    let (run, _) = try suggestionRun(source)
    return suggestionReview(run, source: source)
  }

  public func generateKnowledgeSuggestions(for source: WikiKnowledgeSource, provider: any WikiKnowledgeSuggestionProvider,
    maximumBatches: Int = 8
  ) async throws -> WikiKnowledgeSuggestionReview {
    guard (1...16).contains(maximumBatches) else { throw WikiError.invalidSource("제안 생성 설정을 확인해 주세요.") }
    let providerID = provider.identifier
    guard Self.suggestionText(providerID, maximum: 512) else { throw WikiError.invalidSource("제안 생성 모델 ID를 확인해 주세요.") }
    let maximumBlocks = min(12, max(1, provider.maximumBlocksPerRequest))
    let maximumBytes = min(maximumBlocks * 1200, 4800)
    guard proposalOperations.insert("knowledge-extraction").inserted else {
      throw WikiError.unavailable("다른 자료에서 지식 제안을 준비하고 있습니다.")
    }
    defer { proposalOperations.remove("knowledge-extraction") }
    let vocabulary = try SuggestionVocabulary(knowledgeGraphSchema().profile ?? .personal)
    var (run, previous) = try suggestionRun(source)
    if run.finished {
      _ = try knowledgeCurrentSource(source)
      return suggestionReview(run, source: source)
    }
    try provider.checkAvailability()
    #if DEBUG
    let profile = ProcessInfo.processInfo.environment["FOLIO_PROFILE_KNOWLEDGE"] == "1"
      ? Logger(subsystem: "com.axient.Folio", category: "KnowledgeSuggestionTiming") : nil
    #endif
    var remaining = maximumBatches
    var currentSection: WikiKnowledgeSuggestionSection?
    while !run.finished && remaining > 0 {
      try Task.checkCancellation()
      let material: WikiKnowledgeSuggestionSection
      if let currentSection { material = currentSection }
      else {
        #if DEBUG
        let started = ProcessInfo.processInfo.systemUptime
        #endif
        material = try knowledgeSuggestionBlocks(for: source, section: run.section)
        #if DEBUG
        profile?.notice("prepare section=\(run.section, privacy: .public) blocks=\(material.blocks.count, privacy: .public) seconds=\(ProcessInfo.processInfo.systemUptime - started, privacy: .public)")
        #endif
        currentSection = material
        let fingerprint = try Self.suggestionID([pdfOCRProfile.identifier] + material.blocks.map(\.id))
        if run.sectionFingerprint != fingerprint { run.offset = 0 }
        run.sectionFingerprint = fingerprint
        if material.page != nil {
          let pageIndex = run.section
          run.pdfInputIssues?.removeAll { $0.pageIndex == pageIndex }
          if let issue = material.inputIssue { run.pdfInputIssues = (run.pdfInputIssues ?? []) + [issue] }
        }
      }
      run.total = material.total
      run.incomplete = run.incomplete || material.incomplete
      let pending = material.blocks.dropFirst(run.offset)
      var byteCount = 0
      let fitting = pending.prefix(maximumBlocks).prefix { block in
        let count = block.text.utf8.count
        guard count <= maximumBytes - byteCount else { return false }
        byteCount += count
        return true
      }
      let blocks = fitting.isEmpty ? pending.prefix(1) : fitting
      if fitting.isEmpty && !blocks.isEmpty {
        run.incomplete = true
      } else if !blocks.isEmpty {
        let input = WikiKnowledgeSuggestionInput(blocks: blocks.enumerated().map {
          .init(key: $0.offset, text: $0.element.text)
        }, predicates: vocabulary.predicates(for: blocks), sourceKind: source.kind)
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        let digest = SourceDigest.sha256(try encoder.encode([providerID, source.indexRevision]
          + blocks.map(\.id) + [SourceDigest.sha256(try encoder.encode(input))]))
        #if DEBUG
        let started = ProcessInfo.processInfo.systemUptime
        #endif
        let output = try await provider.extract(input)
        #if DEBUG
        profile?.notice("model section=\(run.section, privacy: .public) offset=\(run.offset, privacy: .public) blocks=\(blocks.count, privacy: .public) concepts=\(output.concepts.count, privacy: .public) relations=\(output.relations.count, privacy: .public) seconds=\(ProcessInfo.processInfo.systemUptime - started, privacy: .public)")
        #endif
        try Task.checkCancellation()
        _ = try knowledgeCurrentSource(source)
        if material.page != nil { try pdfOCRProfile.validate() }
        let provenance = try KnowledgeProvenance(origin: .modelProposal, providerID: providerID,
          inputDigest: digest).validated()
        let additions = try validatedSuggestions(output, blocks: Array(blocks), page: material.page,
          vocabulary: vocabulary, provenance: provenance, maximumConcepts: max(8, maximumBlocks))
        var seen = Set(run.candidates.map(\.id))
        let fresh = additions.filter { seen.insert($0.id).inserted }
        if run.candidates.count + fresh.count > 800 {
          run.incomplete = true
          run.finished = true
          try storeSuggestionRun(run, source: source, previous: previous)
          break
        }
        run.candidates += fresh
      }
      run.offset += blocks.count
      if run.offset >= material.blocks.count {
        run.section += 1
        run.offset = 0
        run.sectionFingerprint = nil
        currentSection = nil
      }
      run.finished = run.section >= material.total
      previous = try storeSuggestionRun(run, source: source, previous: previous)
      #if DEBUG
      profile?.notice("checkpoint section=\(run.section, privacy: .public) offset=\(run.offset, privacy: .public) candidates=\(run.candidates.count, privacy: .public)")
      #endif
      remaining -= 1
    }
    return suggestionReview(run, source: source)
  }

  private func validatedSuggestions(_ output: WikiKnowledgeSuggestionOutput, blocks: [WikiKnowledgeEvidence],
    page: WikiPDFKnowledgePage?, vocabulary: SuggestionVocabulary,
    provenance: KnowledgeProvenance, maximumConcepts: Int
  ) throws -> [WikiKnowledgeSuggestion] {
    struct Quote: Hashable {
      let block: Int
      let text: String
    }
    let proposedConcepts = output.concepts.prefix(maximumConcepts)
    var references = proposedConcepts.map { Quote(block: $0.block, text: $0.quote) }
    for concept in proposedConcepts {
      if let claim = concept.claim { references.append(Quote(block: concept.block, text: claim.quote)) }
    }
    references += output.relations.prefix(8).map { Quote(block: $0.block, text: $0.quote) }
    var seenQuotes = Set<Quote>()
    var evidenceByQuote: [Quote: WikiKnowledgeEvidence] = [:]
    for quote in references where blocks.indices.contains(quote.block) && quote.text.utf8.count <= 2400 {
      if seenQuotes.insert(quote).inserted {
        evidenceByQuote[quote] = try knowledgeSuggestionQuote(quote.text, in: blocks[quote.block], page: page)
      }
    }
    func quotedEvidence(block: Int, text: String, conditions: [String]) -> WikiKnowledgeEvidence? {
      guard let evidence = evidenceByQuote[.init(block: block, text: text)], conditions.count <= 8,
        conditions.allSatisfy({ Self.suggestionText($0, maximum: 512) && text.utf8.containsExact($0.utf8) })
      else { return nil }
      return evidence
    }
    var concepts: [Int: WikiKnowledgeSuggestion] = [:]
    var result: [WikiKnowledgeSuggestion] = []
    let duplicateKeys = Set(Dictionary(grouping: proposedConcepts, by: \.key).filter { $0.value.count > 1 }.keys)
    for proposed in proposedConcepts {
      guard !duplicateKeys.contains(proposed.key), blocks.indices.contains(proposed.block),
        Self.suggestionText(proposed.name, maximum: 512),
        proposed.quote.utf8.containsExact(proposed.name.utf8),
        let evidence = evidenceByQuote[.init(block: proposed.block, text: proposed.quote)] else { continue }
      let id = try Self.suggestionID([evidence.id, proposed.name, proposed.kind.rawValue])
      let suggestion = WikiKnowledgeSuggestion(id: id, evidence: evidence, provenance: provenance,
        concept: .init(name: proposed.name, kind: proposed.kind), claim: nil, relation: nil)
      concepts[proposed.key] = suggestion
      result.append(suggestion)
    }
    for proposed in output.relations.prefix(8) {
      guard let subject = concepts[proposed.subject], let object = concepts[proposed.object], subject.id != object.id,
        let subjectKind = subject.concept?.kind, let objectKind = object.concept?.kind,
        let evidence = quotedEvidence(block: proposed.block, text: proposed.quote, conditions: proposed.conditions),
        let subjectName = subject.concept?.name, let objectName = object.concept?.name,
        evidence.text.utf8.containsExact(subjectName.utf8), evidence.text.utf8.containsExact(objectName.utf8) else { continue }
      let predicate: PredicateDefinition
      if let existing = vocabulary.resolve(proposed, subject: .init(subjectKind), object: .init(objectKind)) {
        guard SuggestionVocabulary.supportsConcepts(existing) else { continue }
        predicate = existing
      } else {
        guard let definition = proposed.definition, Self.suggestionText(proposed.predicate, maximum: 120),
          Self.suggestionText(definition, maximum: 512) else { continue }
        let identity = try Self.suggestionID([proposed.predicate, definition, subjectKind.rawValue, objectKind.rawValue])
        predicate = .init(id: "urn:folio:predicate:personal:" + identity, label: proposed.predicate,
          definition: definition, subjectKinds: [.init(subjectKind)], objectKinds: [.init(objectKind)])
      }
      let id = try Self.suggestionID([evidence.id, subject.id, predicate.id, object.id, proposed.polarity.rawValue] + proposed.conditions)
      result.append(.init(id: id, evidence: evidence, provenance: provenance, concept: nil, claim: nil,
        relation: .init(subject: subject.id, object: object.id, predicate: predicate,
          polarity: proposed.polarity, conditions: proposed.conditions)))
    }
    for proposed in proposedConcepts {
      guard let claim = proposed.claim, let concept = concepts[proposed.key],
        let evidence = quotedEvidence(block: proposed.block, text: claim.quote, conditions: claim.conditions),
        evidence.text != proposed.name, evidence.text.utf8.containsExact(proposed.name.utf8),
        evidence.text.utf8.containsExact(proposed.quote.utf8) || proposed.quote.utf8.containsExact(evidence.text.utf8),
        !result.contains(where: { $0.relation != nil && $0.evidence.id == evidence.id }) else { continue }
      let id = try Self.suggestionID(["claim", evidence.id, concept.id, claim.polarity.rawValue] + claim.conditions)
      result.append(.init(id: id, evidence: evidence, provenance: provenance, concept: nil,
        claim: .init(subject: concept.id, polarity: claim.polarity, conditions: claim.conditions), relation: nil))
    }
    return result
  }

  private static func suggestionText(_ text: String, maximum: Int) -> Bool {
    !text.isEmpty && text.utf8.count <= maximum && text == text.trimmingCharacters(in: .whitespacesAndNewlines)
      && !text.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
  }

  private static func suggestionID(_ parts: [String]) throws -> String {
    SourceDigest.sha256(try JSONEncoder().encode(parts))
  }

  func suggestionReview(_ run: WikiKnowledgeSuggestionRun, source: WikiKnowledgeSource) -> WikiKnowledgeSuggestionReview {
    .init(source: source, candidates: run.candidates, finished: run.finished, incomplete: run.incomplete || !run.finished,
      processedSections: min(run.section, run.total), totalSections: run.total, pdfInputIssues: run.pdfInputIssues ?? [])
  }

  func suggestionRun(_ source: WikiKnowledgeSource) throws -> (WikiKnowledgeSuggestionRun, String?) {
    try requireKnowledgeAccess()
    guard source.id.utf8.count == 64, acceptsKnowledgeScope(source.scopeID) else {
      throw WikiError.changedSource
    }
    let path = suggestionPath(source)
    let root = receiptDirectory.deletingLastPathComponent()
    guard FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) else {
      return (.init(sourceRevision: source.indexRevision), nil)
    }
    let bytes = try CoordinatedFiles.read(root: root, path: path, maximumBytes: 3 * 1024 * 1024)
    var run = try JSONDecoder().decode(WikiKnowledgeSuggestionRun.self, from: bytes)
    guard (1...2).contains(run.version), run.sourceRevision == source.indexRevision else { throw WikiError.changedSource }
    // Version 1 never asked for standalone claims. Revisit the text on the next
    // analysis, preserving candidate IDs, decisions and outstanding review work.
    if run.version == 1 {
      run = .init(sourceRevision: run.sourceRevision, candidates: run.candidates, pdfInputIssues: run.pdfInputIssues)
    }
    return (run, SourceDigest.sha256(bytes))
  }

  @discardableResult
  func storeSuggestionRun(_ run: WikiKnowledgeSuggestionRun, source: WikiKnowledgeSource, previous: String?) throws -> String {
    try requireKnowledgeAccess()
    let root = receiptDirectory.deletingLastPathComponent()
    let directory = root.appendingPathComponent("KnowledgeSuggestions", isDirectory: true)
    guard directory.standardizedFileURL.path == directory.resolvingSymlinksInPath().path else { throw WikiError.changedSource }
    try WikiLocalStorage.createDirectory(directory)
    let bytes = try JSONEncoder().encode(run)
    guard bytes.count <= 3 * 1024 * 1024 else { throw WikiError.unavailable("이 자료의 제안 저장 한도에 도달했습니다.") }
    try CoordinatedFiles.write(root: root, path: suggestionPath(source), expectedRevision: previous, bytes: bytes)
    return SourceDigest.sha256(bytes)
  }

  private func suggestionPath(_ source: WikiKnowledgeSource) -> String {
    "KnowledgeSuggestions/" + SourceDigest.sha256(source.id + ":" + source.indexRevision) + ".json"
  }
}

/// Model input is limited to relations between named concepts. Review still
/// checks the actual endpoint types before a relation can be saved.
private struct SuggestionVocabulary {
  typealias Predicate = PredicateDefinition
  let byID: [String: Predicate]
  let core: [Predicate]
  let custom: [Predicate]

  init(_ profile: OntologyProfile) {
    let lookup = Dictionary(uniqueKeysWithValues: profile.predicates.map { ($0.id, $0) })
    byID = lookup
    core = OntologyProfile.personal.predicates.compactMap { lookup[$0.id] }.filter(Self.supportsConcepts)
    custom = profile.predicates.filter {
      Self.supportsConcepts($0) && $0.definition.utf8.count <= 256 && OntologyProfile.personal.predicate(id: $0.id) == nil
    }.sorted { $0.id < $1.id }
  }

  static func supportsConcepts(_ predicate: Predicate) -> Bool {
    let kinds: Set<EndpointKind> = [.concept, .class, .individual]
    return !kinds.isDisjoint(with: predicate.subjectKinds) && !kinds.isDisjoint(with: predicate.objectKinds)
  }

  func predicates(for blocks: ArraySlice<WikiKnowledgeEvidence>) -> [Predicate] {
    guard custom.count > 4 else { return core + custom }
    let text = blocks.map { ConceptLabel.key($0.text) }.joined(separator: "\n")
    var relevant: [Predicate] = []
    var remaining: [Predicate] = []
    for predicate in custom {
      if ([predicate.label] + predicate.aliases).contains(where: { text.contains(ConceptLabel.key($0)) }) {
        relevant.append(predicate)
        if relevant.count == 4 { break }
      } else { remaining.append(predicate) }
    }
    return core + (relevant + remaining).prefix(4)
  }

  func resolve(_ proposal: WikiKnowledgeSuggestionOutput.Relation, subject: EndpointKind,
    object: EndpointKind) -> Predicate? {
    if let known = byID[proposal.predicate] ?? byID["urn:folio:predicate:" + proposal.predicate] { return known }
    let key = ConceptLabel.key(proposal.predicate)
    let matches = byID.values.filter { predicate in
      predicate.allows(subject: subject, object: object)
        && (proposal.definition == nil || proposal.definition == predicate.definition)
        && ([predicate.label] + predicate.aliases).contains { ConceptLabel.key($0) == key }
    }
    return matches.count == 1 ? matches.first : nil
  }
}

private extension String.UTF8View {
  func containsExact(_ substring: Self) -> Bool {
    Data(self).range(of: Data(substring)) != nil
  }
}
