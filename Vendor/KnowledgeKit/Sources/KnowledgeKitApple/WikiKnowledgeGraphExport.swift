import FolioOntology
import Foundation
import FolioKnowledge

public struct WikiKnowledgeGraphExport: Sendable {
  public let data: Data
  public let fingerprint: String
  public let complete: Bool
  public let omittedEvidenceIDs: [String]
  public let diagnostics: [String]
  public let atomicSnapshot = false
}

extension WikiWorkspace {
  /// A fixed, reified JSON-LD profile. Exporting a reviewed claim never asserts
  /// an unconditional RDF triple or promotes a derived note to primary evidence.
  public func exportKnowledgeGraphJSONLD(documentID: String? = nil, includePersonal: Bool = true,
    includeDerived: Bool = false
  ) async throws -> WikiKnowledgeGraphExport {
    let formatter = GraphJSONLD(workspaceID: workspaceID)
    var read = try await knowledgeGraphRead(scope: .init(documentID: documentID, includePersonal: includePersonal), maximumScan: 32_768)
    var graph: [[String: Any]] = []
    var outputBytes = 1_024
    var diagnostics = read.inventory.diagnostics.isEmpty ? []
      : ["일부 지식 메타데이터를 확인하지 못했습니다(\(read.inventory.diagnostics.count)개)."]
    var omittedEvidence = Set<String>()
    var verifiedEvidence: [String: WikiKnowledgeEvidence] = [:]
    var currentness = read.inventory.recordCurrentness
    for raw in read.rawRecords.values.sorted(by: { $0.payload.id < $1.payload.id }) {
      try Task.checkCancellation()
      var evidenceCurrent = false
      do {
        evidenceCurrent = try knowledgeGraphBindingIsCurrent(raw, validateEvidence: true)
        if evidenceCurrent { read.strictRecordIDs.insert(raw.payload.id) }
        currentness[raw.payload.id] = evidenceCurrent ? (raw.payload.evidence.isEmpty ? .notApplicable : .current) : .changed
      } catch is CancellationError { throw CancellationError() }
      catch {
        currentness[raw.payload.id] = (error as? WikiError) == .changedSource ? .changed : .inaccessible
        diagnostics.append("\(raw.payload.id): 원문이나 연결을 읽을 수 없어 해당 인용을 내보내지 않았습니다.")
      }
      let references = raw.payload.evidence.map { evidence -> [String: String] in
        if evidenceCurrent { verifiedEvidence[evidence.id] = evidence }
        else { omittedEvidence.insert(evidence.id) }
        return ["@id": formatter.evidenceIRI(evidence.id)]
      }
      let currentEvidenceIDs = evidenceCurrent ? Set(raw.payload.evidence.map(\.id)) : []
      switch raw.payload {
      case .concept(let value):
        var node: [String: Any] = ["@id": formatter.iri(.init(kind: .concept, recordID: value.id)),
          "@type": "KnowledgeNode", "recordID": value.id, "revision": raw.revision,
          "nodeKind": value.effectiveNodeKind.rawValue, "reviewState": value.state.rawValue,
          "labels": value.labels.map { ["language": $0.language, "preferred": $0.preferred, "aliases": $0.aliases] as [String: Any] },
          "domainLabel": value.domain, "evidence": references,
          "evidenceCurrentness": currentness[value.id]?.rawValue ?? "unknown"]
        if let provenance = value.provenance { node["authorship"] = GraphJSONLD.provenance(provenance) }
        let modelMentions: [[String: Any]] = value.mentions.compactMap { mention in
          guard currentEvidenceIDs.contains(mention.evidence.id), let provenance = mention.proposalProvenance else { return nil }
          return ["evidence": ["@id": formatter.evidenceIRI(mention.evidence.id)], "authorship": GraphJSONLD.provenance(provenance)]
        }
        if !modelMentions.isEmpty { node["modelMentions"] = modelMentions }
        if let definition = value.definition { node["definition"] = formatter.text(definition, verifiedEvidenceIDs: currentEvidenceIDs) }
        try GraphJSONLD.append(node, to: &graph, usedBytes: &outputBytes)
      case .assertion(let value):
        var claim: [String: Any] = ["@id": formatter.iri(.init(kind: .assertion, recordID: value.id)),
          "@type": "Claim", "recordID": value.id, "revision": raw.revision,
          "recordedStatement": formatter.text(value.statement, verifiedEvidenceIDs: currentEvidenceIDs), "polarity": value.polarity.rawValue,
          "reviewState": value.state.rawValue, "conditions": value.conditions.map { formatter.text($0, verifiedEvidenceIDs: currentEvidenceIDs) },
          "concepts": value.conceptIDs.map { ["@id": formatter.iri(.init(kind: .concept, recordID: $0))] },
          "evidence": references, "evidenceCurrentness": currentness[value.id]?.rawValue ?? "unknown"]
        if let provenance = value.provenance { claim["authorship"] = GraphJSONLD.provenance(provenance) }
        if let value = value.value { claim["value"] = formatter.text(value, verifiedEvidenceIDs: currentEvidenceIDs) }
        if let unit = value.unit { claim["unit"] = formatter.text(unit, verifiedEvidenceIDs: currentEvidenceIDs) }
        if let edition = value.edition { claim["edition"] = formatter.text(edition, verifiedEvidenceIDs: currentEvidenceIDs) }
        if let previous = value.revises { claim["revises"] = ["@id": formatter.iri(previous)] }
        if case .binary(let subject, let predicateID, let object)? = value.form {
          claim["subject"] = ["@id": formatter.iri(subject)]
          claim["predicate"] = ["@id": formatter.predicateIRI(predicateID)]
          claim["predicateID"] = predicateID
          if let node = object.node { claim["object"] = ["@id": formatter.iri(node)] }
          else { claim["objectField"] = "value" }
          if let digest = raw.record.fields["graphBinding"]?.objectValue?["predicateSemanticDigest"]?.stringValue {
            claim["predicateSemanticDigest"] = digest
          }
        }
        try GraphJSONLD.append(claim, to: &graph, usedBytes: &outputBytes)
      case .ocrMigration: continue
      }
    }
    for evidence in verifiedEvidence.values.sorted(by: { $0.id < $1.id }) {
      try GraphJSONLD.append(formatter.evidence(evidence), to: &graph, usedBytes: &outputBytes)
    }
    for id in omittedEvidence.sorted() {
      try GraphJSONLD.append(["@id": formatter.evidenceIRI(id), "@type": "UnavailableEvidence",
        "evidenceID": id, "omitted": true], to: &graph, usedBytes: &outputBytes)
    }
    for definition in read.inventory.predicates.sorted(by: { $0.id < $1.id }) {
      var node: [String: Any] = ["@id": formatter.predicateIRI(definition.id), "@type": "PredicateDefinition", "predicateID": definition.id,
        "label": definition.label, "aliases": definition.aliases, "definition": definition.definition,
        "subjectKinds": definition.subjectKinds.map(\.rawValue),
        "objectKinds": definition.objectKinds.map(\.rawValue), "rule": definition.rule.rawValue]
      if let profile = read.profile {
        node["semanticDigest"] = try definition.semanticDigest(profileID: profile.profileID, schemaVersion: profile.schemaVersion)
      }
      if let standard = GraphJSONLD.standardPredicate(definition) { node["correspondingPredicate"] = ["@id": standard] }
      try GraphJSONLD.append(node, to: &graph, usedBytes: &outputBytes)
    }
    var derivedComplete = true
    if includeDerived, read.profile != nil {
      let previousDiagnostics = read.inventory.diagnostics.count
      let rules = try graphRules(read: &read, startingAt: nil, maximumDepth: 16)
      if read.inventory.diagnostics.count > previousDiagnostics {
        diagnostics.append("전제에 충돌이 있거나 전부 확인할 수 없어 일부 관계를 추론에서 제외했습니다.")
      }
      var remaining = 2_000
      var results = 0
      for vertex in rules.nodes.sorted(by: { $0.reference.id < $1.reference.id }) {
        guard remaining > 0, results < 20 else { derivedComplete = false; break }
        let relations = try rules.relations(from: vertex.reference, maximumDepth: 16, maximumWork: remaining)
        remaining -= relations.work
        derivedComplete = derivedComplete && relations.complete
        for relation in relations.relations where !relation.direct {
          guard results < 20 else { derivedComplete = false; break }
          let identity = [relation.subject.id, relation.predicateID, relation.object.id]
            + relation.proof.flatMap { [$0.assertionID, $0.revision, $0.reversed ? "reverse" : "forward"] }
          let digest = SourceDigest.sha256(try JSONEncoder().encode(identity))
          let personalPremises = relation.proof.contains { step in
            guard let raw = read.rawRecords[step.assertionID], case .assertion(let assertion) = raw.payload else { return false }
            return assertion.provenance?.isPersonal == true || assertion.allEvidence.isEmpty
          }
          try GraphJSONLD.append(["@id": formatter.derivedIRI(digest), "@type": "DerivedRelation",
            "subject": ["@id": formatter.iri(relation.subject)], "predicate": ["@id": formatter.predicateIRI(relation.predicateID)],
            "predicateID": relation.predicateID,
            "object": ["@id": formatter.iri(relation.object)], "direct": false,
            "proof": relation.proof.map { ["assertion": ["@id": formatter.iri(.init(kind: .assertion, recordID: $0.assertionID))],
              "revision": $0.revision, "reversed": $0.reversed] as [String: Any] },
            "calculationSource": personalPremises ? "personalRecords" : "sourceBackedRecords", "complete": relations.complete,
            "profileIdentity": read.profile?.profileID ?? "", "atomicSnapshot": false], to: &graph, usedBytes: &outputBytes)
          results += 1
        }
      }
      if !derivedComplete { diagnostics.append("추론 경로가 제외되거나 조회 한도에 도달해 계산 관계를 일부만 내보냈습니다.") }
    } else if includeDerived {
      derivedComplete = false; diagnostics.append("관계 정의가 없어 계산 관계를 내보내지 않았습니다.")
    }
    // Only the durable workspace UUID names exported resources. Source paths,
    // account/admission scope, credentials and provider configuration stay private.
    try await validateGraphRead(read)
    if !verifiedEvidence.isEmpty {
      let items = verifiedEvidence.values.sorted { $0.id < $1.id }
      for offset in stride(from: 0, to: items.count, by: 1_000) {
        _ = try readKnowledgeEvidence(Array(items[offset..<min(offset + 1_000, items.count)]))
      }
    }
    try requireKnowledgeAccess()
    diagnostics.sort()
    let complete = read.inventory.complete && omittedEvidence.isEmpty && derivedComplete
    let manifest: [String: Any] = ["@id": formatter.manifestIRI, "@type": "ExportManifest",
      "profile": "folio.reified-knowledge.v1", "fingerprint": read.inventory.fingerprint,
      "schemaRevision": read.inventory.schemaRevision.map { $0 as Any } ?? NSNull(), "complete": complete,
      "schemaReadable": read.inventory.schemaReadable,
      "includePersonal": includePersonal, "includeDerived": includeDerived,
      "selectedDocumentID": documentID.map { $0 as Any } ?? NSNull(), "omittedEvidenceIDs": omittedEvidence.sorted(),
      "diagnostics": diagnostics, "atomicSnapshot": false]
    try GraphJSONLD.append(manifest, to: &graph, usedBytes: &outputBytes)
    let object: [String: Any] = ["@context": GraphJSONLD.context, "@graph": graph]
    let bytes = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes])
    guard bytes.count <= 256 * 1024 * 1024 else { throw WikiError.unavailable("지식 내보내기가 256 MiB를 넘습니다. 선택 범위를 좁혀 주세요.") }
    return .init(data: bytes, fingerprint: SourceDigest.sha256(bytes), complete: complete,
      omittedEvidenceIDs: omittedEvidence.sorted(), diagnostics: diagnostics)
  }
}

private struct GraphJSONLD {
  private let namespace: String

  init(workspaceID: UUID) {
    namespace = "urn:folio:workspace:" + workspaceID.uuidString.lowercased() + ":"
  }

  static func append(_ resource: [String: Any], to graph: inout [[String: Any]], usedBytes: inout Int) throws {
    try Task.checkCancellation()
    let encoded = try JSONSerialization.data(withJSONObject: resource, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes])
    // Nesting this object under @graph adds four indentation bytes per line.
    let framedBytes = encoded.count + 4 * encoded.filter { $0 == 10 }.count + 6
    guard framedBytes <= 256 * 1024 * 1024 - usedBytes else {
      throw WikiError.unavailable("지식 내보내기가 256 MiB를 넘습니다. 선택 범위를 좁혀 주세요.")
    }
    usedBytes += framedBytes; graph.append(resource)
  }

  static var context: [String: Any] {
    ["@version": NSDecimalNumber(string: "1.1"), "@vocab": "urn:folio:export:v1:",
      "subject": ["@type": "@id"], "predicate": ["@type": "@id"], "object": ["@type": "@id"],
      "correspondingPredicate": ["@type": "@id"]]
  }

  func iri(_ reference: RecordReference) -> String {
    namespace + "knowledge:" + reference.kind.rawValue + ":" + Self.component(reference.recordID)
  }
  func evidenceIRI(_ id: String) -> String { namespace + "evidence:" + Self.component(id) }
  func predicateIRI(_ id: String) -> String { namespace + "predicate:" + Self.component(id) }
  func derivedIRI(_ digest: String) -> String { namespace + "derived:" + Self.component(digest) }
  var manifestIRI: String { namespace + "export:manifest" }
  private static func component(_ value: String) -> String {
    let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? SourceDigest.sha256(value)
  }
  static func provenance(_ value: KnowledgeProvenance) -> [String: Any] {
    var result: [String: Any] = ["origin": value.origin.rawValue]
    if let digest = value.inputDigest { result["inputDigest"] = digest }
    return result
  }
  func text(_ value: WikiKnowledgeAssertionText, verifiedEvidenceIDs: Set<String>) -> [String: Any] {
    var result: [String: Any] = ["origin": value.origin.rawValue,
      "citationEvidence": value.citations.map { ["@id": evidenceIRI($0.evidenceID)] }]
    if value.origin != .quoted || (!value.citations.isEmpty && value.citations.allSatisfy({ verifiedEvidenceIDs.contains($0.evidenceID) })) {
      result["text"] = value.text
    } else { result["omitted"] = true }
    return result
  }
  func evidence(_ evidence: WikiKnowledgeEvidence) -> [String: Any] {
    var result: [String: Any] = ["@id": evidenceIRI(evidence.id), "@type": "SourceEvidence",
      "evidenceID": evidence.id, "quote": evidence.text, "sourceRecordID": evidence.source.documentID,
      "sourceRevision": evidence.source.revision, "ownerRevision": evidence.source.documentRevision,
      "sourceKind": evidence.source.kind.rawValue, "evidenceCurrentness": "current"]
    switch evidence.location {
    case .markdown(_, let range):
      result["producer"] = "original-utf8"
      result["selector"] = ["@type": "FolioUTF8DataPositionSelector", "byteStart": range.lowerBound,
        "byteEnd": range.upperBound, "startLine": range.startLine, "endLine": range.endLine]
    case .pdf(let page, let label, let range, let digest, let bounds):
      result["producer"] = evidence.pdfRegion?.producer ?? WikiPDFExtractor.identifier
      result["selector"] = ["@type": "FolioPDFRepresentationSelector", "pageIndex": page, "pageLabel": label,
        "representationSHA256": digest, "byteStart": range.lowerBound, "byteEnd": range.upperBound,
        "bounds": bounds.map { ["x": $0.x, "y": $0.y, "width": $0.width, "height": $0.height] },
        "coordinates": "unrotatedCropBox.normalized.bottomLeft"]
    }
    if let region = evidence.pdfRegion {
      result["producer"] = region.producer; result["recognitionKind"] = region.kind.rawValue
      result["groupIndex"] = region.groupIndex
      if let image = region.imageIndex { result["imageIndex"] = image }
    }
    return result
  }
  static func standardPredicate(_ value: PredicateDefinition) -> String? {
    switch (value.id, value.rule) {
    case ("urn:folio:predicate:broader", .broaderReachable): "http://www.w3.org/2004/02/skos/core#broader"
    case ("urn:folio:predicate:related", .symmetric): "http://www.w3.org/2004/02/skos/core#related"
    case ("urn:folio:predicate:subclassOf", .subclassReachable): "http://www.w3.org/2000/01/rdf-schema#subClassOf"
    case ("urn:folio:predicate:instanceOf", .instanceInheritance): "http://www.w3.org/1999/02/22-rdf-syntax-ns#type"
    default: nil
    }
  }
}
