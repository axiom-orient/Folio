import FolioKnowledge
import Foundation
import OSLog

public struct WikiKnowledgeSuggestionInput: Encodable, Sendable {
  public struct Block: Encodable, Sendable {
    public let key: Int
    public let text: String
  }
  public let blocks: [Block]
  public let predicates: [WikiKnowledgePredicateDefinition]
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
  public struct Concept: Codable, Sendable {
    public let key: Int
    public let name: String
    public let kind: WikiKnowledgeNodeKind
    public let block: Int
    public let quote: String

    public init(key: Int, name: String, kind: WikiKnowledgeNodeKind, block: Int, quote: String) {
      self.key = key; self.name = name; self.kind = kind; self.block = block; self.quote = quote
    }
  }
  public struct Relation: Codable, Sendable {
    public let subject: Int
    public let object: Int
    public let predicate: String
    public let definition: String?
    public let polarity: WikiKnowledgeAssertion.Polarity
    public let conditions: [String]
    public let block: Int
    public let quote: String

    public init(subject: Int, object: Int, predicate: String, definition: String? = nil,
      polarity: WikiKnowledgeAssertion.Polarity, conditions: [String] = [], block: Int, quote: String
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
  public let provenance: WikiKnowledgeProvenance
  public var state: State { recordID != nil ? .accepted : rejected ? .rejected : .reviewable }
  public enum State: Sendable { case reviewable, accepted, rejected }

  public struct Concept: Codable, Sendable {
    public let name: String
    public let kind: WikiKnowledgeNodeKind
  }
  public struct Relation: Codable, Sendable {
    public let subject: String
    public let object: String
    public let predicate: WikiKnowledgePredicateDefinition
    public let polarity: WikiKnowledgeAssertion.Polarity
    public let conditions: [String]
  }
  public let concept: Concept?
  public let relation: Relation?
  public internal(set) var recordID: String?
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

public struct WikiKnowledgeSuggestionReview: Sendable {
  public let source: WikiKnowledgeSource
  public let candidates: [WikiKnowledgeSuggestion]
  public let finished: Bool
  public let incomplete: Bool
  public let processedSections: Int
  public let totalSections: Int
}

struct WikiKnowledgeSuggestionRun: Codable {
  var version = 1
  let sourceRevision: String
  var candidates: [WikiKnowledgeSuggestion] = []
  var section = 0
  var offset = 0
  var sectionFingerprint: String?
  var total = 0
  var finished = false
  var incomplete = false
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
      throw WikiError.unavailable("다른 자료의 개념과 관계를 찾고 있습니다.")
    }
    defer { proposalOperations.remove("knowledge-extraction") }
    let definitions = try knowledgeGraphSchema().profile?.predicates ?? WikiKnowledgeProfile.personal.predicates
    let lookup = Dictionary(uniqueKeysWithValues: definitions.map { ($0.id, $0) })
    // Bound the model prompt. Later, existing custom predicates can also be chosen during review.
    let core = WikiKnowledgeProfile.personal.predicates.compactMap { lookup[$0.id] }
    let custom = definitions.filter { WikiKnowledgeProfile.personal.predicate(id: $0.id) == nil && $0.definition.utf8.count <= 256 }
    let presentedDefinitions = core + custom.sorted { $0.id < $1.id }.prefix(4)
    var (run, previous) = try suggestionRun(source)
    if !run.finished { try provider.checkAvailability() }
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
        }, predicates: presentedDefinitions, sourceKind: source.kind)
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
        let provenance = try WikiKnowledgeProvenance(origin: .modelProposal, providerID: providerID,
          inputDigest: digest).validated()
        let additions = try validatedSuggestions(output, blocks: Array(blocks), page: material.page,
          predicates: lookup, provenance: provenance, maximumConcepts: max(8, maximumBlocks))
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
    page: WikiPDFKnowledgePage?, predicates: [String: WikiKnowledgePredicateDefinition],
    provenance: WikiKnowledgeProvenance, maximumConcepts: Int
  ) throws -> [WikiKnowledgeSuggestion] {
    struct Quote: Hashable {
      let block: Int
      let text: String
    }
    let proposedConcepts = output.concepts.prefix(maximumConcepts)
    let references = proposedConcepts.map { Quote(block: $0.block, text: $0.quote) }
      + output.relations.prefix(8).map { Quote(block: $0.block, text: $0.quote) }
    var seenQuotes = Set<Quote>()
    var evidenceByQuote: [Quote: WikiKnowledgeEvidence] = [:]
    for quote in references where blocks.indices.contains(quote.block) && quote.text.utf8.count <= 2400 {
      if seenQuotes.insert(quote).inserted {
        evidenceByQuote[quote] = try knowledgeSuggestionQuote(quote.text, in: blocks[quote.block], page: page)
      }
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
        concept: .init(name: proposed.name, kind: proposed.kind), relation: nil)
      concepts[proposed.key] = suggestion
      result.append(suggestion)
    }
    for proposed in output.relations.prefix(8) {
      guard let subject = concepts[proposed.subject], let object = concepts[proposed.object], subject.id != object.id,
        let subjectKind = subject.concept?.kind, let objectKind = object.concept?.kind,
        blocks.indices.contains(proposed.block), proposed.conditions.count <= 8,
        proposed.conditions.allSatisfy({ Self.suggestionText($0, maximum: 512) && proposed.quote.utf8.containsExact($0.utf8) }),
        let evidence = evidenceByQuote[.init(block: proposed.block, text: proposed.quote)],
        let subjectName = subject.concept?.name, let objectName = object.concept?.name,
        evidence.text.utf8.containsExact(subjectName.utf8), evidence.text.utf8.containsExact(objectName.utf8) else { continue }
      let predicate: WikiKnowledgePredicateDefinition
      if let existing = predicates[proposed.predicate]
        ?? predicates["urn:folio:predicate:" + proposed.predicate] {
        predicate = existing
      } else {
        guard let definition = proposed.definition, Self.suggestionText(proposed.predicate, maximum: 120),
          Self.suggestionText(definition, maximum: 512) else { continue }
        let identity = try Self.suggestionID([proposed.predicate, definition, subjectKind.rawValue, objectKind.rawValue])
        predicate = .init(id: "urn:folio:predicate:personal:" + identity, label: proposed.predicate,
          definition: definition, subjectKinds: [.init(subjectKind)], objectKinds: [.init(objectKind)])
      }
      let namedKinds: Set<WikiKnowledgeEndpointKind> = [.concept, .class, .individual]
      // The reviewer verifies the type of each actual record. Model kinds are
      // suggestions and can disagree with the proposed predicate.
      guard !namedKinds.isDisjoint(with: predicate.subjectKinds),
        !namedKinds.isDisjoint(with: predicate.objectKinds) else { continue }
      let id = try Self.suggestionID([evidence.id, subject.id, predicate.id, object.id, proposed.polarity.rawValue] + proposed.conditions)
      result.append(.init(id: id, evidence: evidence, provenance: provenance, concept: nil,
        relation: .init(subject: subject.id, object: object.id, predicate: predicate,
          polarity: proposed.polarity, conditions: proposed.conditions)))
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
      processedSections: min(run.section, run.total), totalSections: run.total)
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
    guard run.version == 1, run.sourceRevision == source.indexRevision else { throw WikiError.changedSource }
    // The former candidate limit could stop a dense scan before its last page.
    // Reopen that cursor while retaining all proposals and review decisions.
    if run.finished, run.section < run.total, run.candidates.count <= 400 { run.finished = false }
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

private extension String.UTF8View {
  func containsExact(_ substring: Self) -> Bool {
    Data(self).range(of: Data(substring)) != nil
  }
}
