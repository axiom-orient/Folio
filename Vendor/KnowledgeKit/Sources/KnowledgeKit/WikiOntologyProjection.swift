import Foundation

/// Derived terminology data. Apple consumers validate and decode the evidence payloads.
public struct WikiOntologyMentionRecord: Sendable, Equatable {
  public let id: String
  public let sourceID: String
  /// The source's indexRevision, including its owning document revision.
  public let sourceRevision: String
  public let payload: String
  public init(id: String, sourceID: String, sourceRevision: String, payload: String) {
    self.id = id; self.sourceID = sourceID; self.sourceRevision = sourceRevision; self.payload = payload
  }
}

public struct WikiOntologyProjectionRecord: Sendable, Equatable {
  public let id: String
  public let revision: String
  public let payload: String
  public let labels: [WikiConceptLabel]
  public let mentions: [WikiOntologyMentionRecord]
  public init(id: String, revision: String, payload: String, labels: [WikiConceptLabel], mentions: [WikiOntologyMentionRecord]) {
    self.id = id; self.revision = revision; self.payload = payload; self.labels = labels; self.mentions = mentions
  }
}

public struct WikiOntologyConceptMatch: Sendable, Equatable {
  public let id: String
  public let revision: String
  public let payload: String
  public let matchedLabel: String
}

public struct WikiOntologyConceptMatches: Sendable, Equatable {
  public let matches: [WikiOntologyConceptMatch]
  public let complete: Bool
}

/// Rebuildable binary-relation metadata. No edge is a source assertion by itself.
public struct WikiOntologyEdgeProjection: Sendable, Equatable {
  public let assertionID: String
  public let revision: String
  public let subjectKind: String
  public let subjectID: String
  public let predicateID: String
  public let objectKind: String?
  public let objectID: String?
  public let valueField: Bool
  public let state: String
  public let validationState: String
  public let predicateDigest: String
  public init(assertionID: String, revision: String, subjectKind: String, subjectID: String,
    predicateID: String, objectKind: String? = nil, objectID: String? = nil, valueField: Bool = false,
    state: String, validationState: String, predicateDigest: String
  ) {
    self.assertionID = assertionID; self.revision = revision; self.subjectKind = subjectKind
    self.subjectID = subjectID; self.predicateID = predicateID; self.objectKind = objectKind
    self.objectID = objectID; self.valueField = valueField; self.state = state
    self.validationState = validationState; self.predicateDigest = predicateDigest
  }
}

public struct WikiOntologyDependencyProjection: Sendable, Equatable {
  public let recordID: String
  public let targetKind: String
  public let targetID: String
  public let revision: String
  public init(recordID: String, targetKind: String, targetID: String, revision: String) {
    self.recordID = recordID; self.targetKind = targetKind; self.targetID = targetID; self.revision = revision
  }
}

public struct WikiOntologyGraphProjection: Sendable {
  public let edges: [WikiOntologyEdgeProjection]
  public let dependencies: [WikiOntologyDependencyProjection]
  public let profileIdentity: String
  public let complete: Bool
  public init(edges: [WikiOntologyEdgeProjection], dependencies: [WikiOntologyDependencyProjection],
    profileIdentity: String, complete: Bool
  ) {
    self.edges = edges; self.dependencies = dependencies
    self.profileIdentity = profileIdentity; self.complete = complete
  }
}

extension WikiProjection {
  /// Availability is separate from an empty, not-yet-built manifest.
  public func ontologyComponentAvailable() throws -> Bool {
    try database.ensureOntologyComponent()
  }

  /// Rebuilds only this derived component; durable candidate and writer state are elsewhere.
  public func replaceOntologyRecords(_ records: [WikiOntologyProjectionRecord], manifestRevision: String,
    graph: WikiOntologyGraphProjection? = nil
  ) throws {
    guard !database.readOnly, try database.ensureOntologyComponent(forWriting: true) else { throw WikiError.database("Ontology projection is read-only or unavailable.") }
    try Self.ontologyText(manifestRevision, maximum: 512)
    guard !manifestRevision.isEmpty, records.count <= 100_000, Set(records.map(\.id)).count == records.count else {
      throw WikiError.invalidSource("Expected unique ontology records and a manifest revision.")
    }
    for record in records {
      try Task.checkCancellation()
      try Self.ontologyText(record.id, maximum: 512); try Self.ontologyText(record.revision, maximum: 512)
      try Self.ontologyText(record.payload, maximum: 65_536)
      guard !record.id.isEmpty, !record.revision.isEmpty,
        let fields = try WikiJSONValue.parse(Data(record.payload.utf8)).objectValue,
        try WikiOntologyRecord(fields: fields).recordID == record.id,
        record.labels.count <= 64, record.mentions.count <= 256,
        Set(record.mentions.map(\.id)).count == record.mentions.count else {
        throw WikiError.invalidSource("Invalid ontology projection record.")
      }
      for label in record.labels {
        try Self.ontologyText(label.language, maximum: 64)
        try Self.ontologyText(label.preferred, maximum: 512)
        guard !label.language.isEmpty, !Self.ontologyKey(label.preferred).isEmpty, label.aliases.count <= 256 else {
          throw WikiError.invalidSource("Concept labels require language and a preferred name.")
        }
        for alias in label.aliases { try Self.ontologyText(alias, maximum: 512); guard !Self.ontologyKey(alias).isEmpty else { throw WikiError.invalidSource("Empty concept alias.") } }
      }
      for mention in record.mentions {
        try Self.ontologyText(mention.id, maximum: 512); try Self.ontologyText(mention.sourceID, maximum: 512)
        try Self.ontologyText(mention.sourceRevision, maximum: 512); try Self.ontologyText(mention.payload, maximum: 65_536)
        guard !mention.id.isEmpty, !mention.sourceID.isEmpty, !mention.sourceRevision.isEmpty else {
          throw WikiError.invalidSource("Concept mentions require source-bound identities.")
        }
      }
    }
    if let graph {
      try Self.ontologyText(graph.profileIdentity, maximum: 512)
      let byID = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
      guard graph.edges.count <= records.count, graph.dependencies.count <= 1_000_000,
        Set(graph.edges.map(\.assertionID)).count == graph.edges.count else {
        throw WikiError.invalidSource("Invalid graph projection size or duplicate relation identity.")
      }
      for edge in graph.edges {
        try Task.checkCancellation()
        for text in [edge.assertionID, edge.revision, edge.subjectID, edge.predicateID, edge.predicateDigest]
          + [edge.objectID].compactMap({ $0 }) { try Self.ontologyText(text, maximum: 512) }
        guard let record = byID[edge.assertionID], record.revision == edge.revision,
          ["concept", "assertion"].contains(edge.subjectKind), !edge.subjectID.isEmpty, !edge.predicateID.isEmpty,
          ["draft", "accepted", "retired"].contains(edge.state),
          ["unknown", "current", "changed", "inaccessible", "notApplicable"].contains(edge.validationState),
          edge.valueField ? (edge.objectKind == nil && edge.objectID == nil)
            : (["concept", "assertion"].contains(edge.objectKind ?? "") && !(edge.objectID ?? "").isEmpty) else {
          throw WikiError.invalidSource("Invalid graph projection edge.")
        }
      }
      var dependencyKeys = Set<[String]>()
      for dependency in graph.dependencies {
        try Task.checkCancellation()
        for text in [dependency.recordID, dependency.targetKind, dependency.targetID, dependency.revision] {
          try Self.ontologyText(text, maximum: 512)
          guard !text.isEmpty else { throw WikiError.invalidSource("Empty graph dependency identity.") }
        }
        guard byID[dependency.recordID] != nil,
          dependencyKeys.insert([dependency.recordID, dependency.targetKind, dependency.targetID]).inserted else {
          throw WikiError.invalidSource("Invalid or duplicate graph dependency.")
        }
      }
    }
    try database.transaction {
      try database.clearOntologyComponent()
      for record in records {
        try Task.checkCancellation()
        let metadata = try WikiJSONValue.parse(Data(record.payload.utf8)).objectValue ?? [:]
        let nodeKind = metadata["nodeKind"]?.stringValue ?? (metadata["role"]?.stringValue == "concept" ? "concept" : nil)
        try database.execute("INSERT INTO ontology_records(id,revision,payload,role,version,node_kind,state) VALUES (?,?,?,?,?,?,?)",
          [.text(record.id), .text(record.revision), .text(record.payload), .text(metadata["role"]?.stringValue ?? "concept"),
            .integer(Int64(metadata["schemaVersion"]?.integerValue ?? 1)), nodeKind.map(ProjectionDatabase.Value.text) ?? .null,
            .text(metadata["state"]?.stringValue ?? "accepted")])
        for label in record.labels {
          for name in [label.preferred] + label.aliases {
            let key = Self.ontologyKey(name)
            let phrase: ProjectionDatabase.Value = Self.isOntologyPhrase(key) ? .text(key) : .null
            try database.execute("INSERT OR IGNORE INTO ontology_labels(record_id,label_key,phrase_key,label,language,node_kind) VALUES (?,?,?,?,?,?)",
              [.text(record.id), .text(key), phrase, .text(name), .text(label.language), nodeKind.map(ProjectionDatabase.Value.text) ?? .null])
          }
        }
        for mention in record.mentions {
          try database.execute("INSERT INTO ontology_mentions(record_id,id,source_id,source_revision,payload) VALUES (?,?,?,?,?)",
            [.text(record.id), .text(mention.id), .text(mention.sourceID), .text(mention.sourceRevision), .text(mention.payload)])
        }
      }
      if let graph {
        for edge in graph.edges {
          try Task.checkCancellation()
          try database.execute("INSERT INTO ontology_edges(assertion_id,assertion_revision,subject_kind,subject_id,predicate_id,object_kind,object_id,value_field,state,validation_state,predicate_digest) VALUES (?,?,?,?,?,?,?,?,?,?,?)",
            [.text(edge.assertionID), .text(edge.revision), .text(edge.subjectKind), .text(edge.subjectID), .text(edge.predicateID),
              edge.objectKind.map(ProjectionDatabase.Value.text) ?? .null, edge.objectID.map(ProjectionDatabase.Value.text) ?? .null,
              .integer(edge.valueField ? 1 : 0), .text(edge.state), .text(edge.validationState), .text(edge.predicateDigest)])
        }
        for dependency in graph.dependencies {
          try Task.checkCancellation()
          try database.execute("INSERT INTO ontology_dependencies(record_id,target_kind,target_id,revision) VALUES (?,?,?,?)",
            [.text(dependency.recordID), .text(dependency.targetKind), .text(dependency.targetID), .text(dependency.revision)])
        }
        try database.execute("INSERT OR REPLACE INTO metadata(key,value) VALUES ('ontology_graph_manifest',?)", [.text(manifestRevision)])
        try database.execute("INSERT OR REPLACE INTO metadata(key,value) VALUES ('ontology_profile',?)", [.text(graph.profileIdentity)])
        try database.execute("INSERT OR REPLACE INTO metadata(key,value) VALUES ('ontology_coverage',?)", [.text(graph.complete ? "complete" : "partial")])
      }
      try database.execute("INSERT OR REPLACE INTO metadata(key,value) VALUES ('ontology_manifest',?)", [.text(manifestRevision)])
    }
  }

  /// A graph manifest never authorizes source publication; callers must bind
  /// returned rows to the currently admitted record bytes and query scope.
  public func ontologyGraphManifestRevision() throws -> String? {
    guard try database.ensureOntologyComponent() else { return nil }
    return try database.rows("SELECT value FROM metadata WHERE key='ontology_graph_manifest'").first?.first ?? nil
  }

  public func ontologyGraphRecordIDs(query: String? = nil, nodeKinds: Set<String> = [],
    offset: Int = 0, limit: Int = 50
  ) throws -> (ids: [String], hasMore: Bool) {
    guard offset >= 0, offset <= 100_000, (1...100).contains(limit),
      nodeKinds.isSubset(of: ["concept", "class", "individual"]) else {
      throw WikiError.invalidSource("Invalid knowledge node page or kind.")
    }
    if let query { try Self.ontologyText(query, maximum: 8_192) }
    guard try database.ensureOntologyComponent() else { return ([], false) }
    let kinds = String(decoding: try JSONEncoder().encode(nodeKinds.sorted()), as: UTF8.self)
    let term = Self.ontologyKey(query ?? "")
    let rows = try database.rows("""
      SELECT r.id FROM ontology_records r
      WHERE (?='' OR EXISTS(SELECT 1 FROM ontology_labels l WHERE l.record_id=r.id AND instr(l.label_key,?)>0))
        AND (?='[]' OR r.node_kind IN (SELECT value FROM json_each(?)))
      ORDER BY r.id LIMIT ? OFFSET ?
      """, [.text(term), .text(term), .text(kinds), .text(kinds), .integer(Int64(limit + 1)), .integer(Int64(offset))])
    return (rows.prefix(limit).compactMap { $0.first ?? nil }, rows.count > limit)
  }

  /// Nil means this component is absent, belongs to an older store epoch or needs rebuilding.
  public func ontologyManifestRevision() throws -> String? {
    guard try database.ensureOntologyComponent() else { return nil }
    return try database.rows("SELECT value FROM metadata WHERE key='ontology_manifest'").first?.first ?? nil
  }

  /// A single phrase arm. No particle stemming or fuzzy merging is performed.
  public func ontologyConceptMatches(query: String, sourceIDs: Set<String>, limit: Int = 60) throws -> WikiOntologyConceptMatches {
    guard (1...60).contains(limit) else { throw WikiError.invalidSource("Concept matching limit must be 1...60.") }
    try Self.ontologyText(query, maximum: 8_192)
    guard try database.ensureOntologyComponent(), !sourceIDs.isEmpty else { return .init(matches: [], complete: true) }
    let scope = try Self.ontologyScope(sourceIDs)
    let exact = Self.ontologyKey(query)
    let characters = CharacterSet.alphanumerics.union(.nonBaseCharacters)
    let words = " " + exact.unicodeScalars.map { characters.contains($0) ? String($0) : " " }.joined()
      .split(whereSeparator: \.isWhitespace).joined(separator: " ") + " "
    let sql = """
      SELECT r.id,r.revision,r.payload,MIN(l.label),
        MIN(CASE WHEN l.label_key=? THEN 0 ELSE 1 END) AS exact_rank,MAX(length(l.label_key)) AS phrase_length
      FROM ontology_records r JOIN ontology_labels l ON l.record_id=r.id
      WHERE (l.label_key=? OR (l.phrase_key IS NOT NULL AND instr(?,' ' || l.phrase_key || ' ')>0))
        AND EXISTS (SELECT 1 FROM ontology_mentions m JOIN knowledge_documents d ON d.id=m.source_id
          WHERE m.record_id=r.id AND m.source_id IN (SELECT value FROM json_each(?)))
      GROUP BY r.id,r.revision,r.payload
      ORDER BY exact_rank,phrase_length DESC,r.id LIMIT ?
      """
    let rows = try database.rows(sql, [.text(exact), .text(exact), .text(words), .text(scope), .integer(Int64(limit + 1))])
    let matches = try rows.prefix(limit).map { row -> WikiOntologyConceptMatch in
      guard let id = row[0], let revision = row[1], let payload = row[2], let label = row[3] else {
        throw WikiError.database("Invalid ontology match; rebuild the component.")
      }
      return .init(id: id, revision: revision, payload: payload, matchedLabel: label)
    }
    return .init(matches: matches, complete: rows.count <= limit)
  }

  /// Caller can ask for limit+1 to report expansion truncation before sending its bounded arm.
  public func ontologyMentions(recordIDs: Set<String>, sourceIDs: Set<String>, limit: Int = 60) throws -> [WikiOntologyMentionRecord] {
    guard (1...1_000).contains(limit) else { throw WikiError.invalidSource("Mention limit must be 1...1,000.") }
    guard try database.ensureOntologyComponent(), !recordIDs.isEmpty, !sourceIDs.isEmpty else { return [] }
    let records = try Self.ontologyScope(recordIDs), sources = try Self.ontologyScope(sourceIDs)
    let sql = """
      SELECT m.id,m.source_id,m.source_revision,m.payload
      FROM ontology_mentions m JOIN knowledge_documents d ON d.id=m.source_id AND d.revision=m.source_revision
      WHERE m.record_id IN (SELECT value FROM json_each(?)) AND m.source_id IN (SELECT value FROM json_each(?))
      GROUP BY m.id,m.source_id,m.source_revision,m.payload ORDER BY m.id,m.source_id LIMIT ?
      """
    return try database.rows(sql, [.text(records), .text(sources), .integer(Int64(limit))]).map { row in
      guard let id = row[0], let sourceID = row[1], let revision = row[2], let payload = row[3] else {
        throw WikiError.database("Invalid ontology mention; rebuild the component.")
      }
      return .init(id: id, sourceID: sourceID, sourceRevision: revision, payload: payload)
    }
  }

  private static func ontologyText(_ value: String, maximum: Int) throws {
    guard value.utf8.count <= maximum, !value.contains("\0") else { throw WikiError.invalidSource("Ontology value exceeds its byte limit or contains a null character.") }
  }
  private static func ontologyScope(_ ids: Set<String>) throws -> String {
    guard ids.count <= 100_000 else { throw WikiError.invalidSource("Ontology source selection is too large.") }
    var minimumBytes = 2
    for id in ids {
      try ontologyText(id, maximum: 512)
      guard !id.isEmpty else { throw WikiError.invalidSource("Empty ontology identity.") }
      minimumBytes += id.utf8.count + 3
      guard minimumBytes <= 1_048_576 else { throw WikiError.invalidSource("Ontology source selection exceeds 1 MiB.") }
    }
    let bytes = try JSONEncoder().encode(ids.sorted())
    guard bytes.count <= 1_048_576 else { throw WikiError.invalidSource("Ontology source selection exceeds 1 MiB.") }
    return String(decoding: bytes, as: UTF8.self)
  }
  private static func ontologyKey(_ value: String) -> String {
    value.precomposedStringWithCanonicalMapping.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }
  private static func isOntologyPhrase(_ value: String) -> Bool {
    let allowed = CharacterSet.alphanumerics.union(.nonBaseCharacters).union(.whitespaces)
    return value.unicodeScalars.allSatisfy(allowed.contains)
  }
}
