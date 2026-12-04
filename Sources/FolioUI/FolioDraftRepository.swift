import Foundation
import FolioKnowledge
import FolioKnowledgeApple

/// Synchronous checkpoints are required at the protected-data and termination boundaries.
/// The repository performs I/O; draft transitions never touch the filesystem.
struct FolioDraftRepository {
  let url: URL
  let legacyURL: URL?
  let accountlessURL: URL?
  static let maximumBytes = 16 * 1024 * 1024

  struct KnowledgeRecovery: Codable {
    let version: Int
    var drafts: [String: FolioKnowledgeDraft]
    var submissions: [String: FolioSubmittedDocument]

    init(drafts: [String: FolioKnowledgeDraft] = [:], submissions: [String: FolioSubmittedDocument] = [:]) {
      version = 1; self.drafts = drafts; self.submissions = submissions
    }
    private enum CodingKeys: String, CodingKey { case version, drafts, submissions }
    private struct Key: CodingKey {
      let stringValue: String
      let intValue: Int? = nil
      init?(stringValue: String) { self.stringValue = stringValue }
      init?(intValue: Int) { return nil }
    }
    init(from decoder: any Decoder) throws {
      let keys = try decoder.container(keyedBy: Key.self)
      guard Set(keys.allKeys.map(\.stringValue)) == Set(["version", "drafts", "submissions"]) else {
        throw WikiError.unavailable("지원하지 않는 지식 복구 기록입니다. 파일은 그대로 보존했습니다.")
      }
      let values = try decoder.container(keyedBy: CodingKeys.self)
      version = try values.decode(Int.self, forKey: .version)
      guard version == 1 else { throw WikiError.unavailable("새 버전에서 저장한 지식 복구 기록입니다. 파일은 그대로 보존했습니다.") }
      drafts = try values.decode([String: FolioKnowledgeDraft].self, forKey: .drafts)
      submissions = try values.decode([String: FolioSubmittedDocument].self, forKey: .submissions)
    }
    func validated() throws -> Self {
      for (key, draft) in drafts {
        try Self.validateKey(key)
        _ = try WikiKnowledgeNodeReference(kind: .concept, recordID: draft.id).validated()
        if let subject = draft.subject { _ = try subject.validated() }
        if let target = draft.target { _ = try target.validated() }
      }
      for (key, submission) in submissions {
        try Self.validateKey(key)
        _ = try WikiKnowledgeNodeReference(kind: .concept, recordID: submission.id).validated()
        _ = try WikiPath.validate(submission.path)
        guard submission.sourceRoot.isFileURL, submission.sourceRevision.utf8.count == 64,
          submission.sourceRevision.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
          submission.requestIdentity.map({ !$0.isEmpty && $0.utf8.count <= 8_192 && !$0.contains("\0") }) ?? true else {
          throw WikiError.unavailable("지식 저장 작업의 복구 정보를 확인할 수 없습니다. 파일은 그대로 보존했습니다.")
        }
      }
      return self
    }
    static func validateKey(_ key: String) throws {
      guard !key.isEmpty, key.utf8.count <= 2_048, !key.contains("\0") else {
        throw WikiError.invalidSource("지식 복구 기록의 구분을 확인할 수 없습니다.")
      }
    }
  }
  var knowledgeURL: URL { url.deletingPathExtension().appendingPathExtension("knowledge.json") }

  init(url: URL, legacyURL: URL? = nil, accountlessURL: URL? = nil) {
    self.url = url
    self.legacyURL = legacyURL
    self.accountlessURL = accountlessURL
  }

  static func storageDirectory(_ override: URL? = nil) throws -> URL {
    let directory = try override ?? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
      appropriateFor: nil, create: true).appendingPathComponent("Folio/Drafts", isDirectory: true)
    try WikiLocalStorage.createDirectory(directory)
    return directory
  }

  /// Separate local and cloud copies while preserving external-folder recovery
  /// across bookmark renewal and folder moves.
  static func workspace(_ id: UUID, location: WikiWorkspaceLocation, accountID: UUID? = nil,
    directory override: URL? = nil
  ) throws -> Self {
    struct Scope: Encodable {
      let kind: String
      let workspaceID: UUID
      let container: String?
      let accountID: UUID?
    }
    let scope: Scope
    switch location {
    case .localManaged(let workspaceID):
      guard workspaceID == id else { throw WikiError.changedSource }
      scope = Scope(kind: "local", workspaceID: id, container: nil, accountID: nil)
    case .managedCloud(let container, let workspaceID):
      guard workspaceID == id, accountID != nil else { throw WikiError.changedSource }
      scope = Scope(kind: "cloud", workspaceID: id, container: container, accountID: accountID)
    case .externalMac:
      scope = Scope(kind: "external", workspaceID: id, container: nil, accountID: nil)
    }
    let directory = try storageDirectory(override)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let key = SourceDigest.sha256(try encoder.encode(scope))
    var accountless: URL?
    if case .managedCloud(let container, _) = location {
      let oldScope = Scope(kind: "cloud", workspaceID: id, container: container, accountID: nil)
      accountless = directory.appendingPathComponent("location-" + SourceDigest.sha256(try encoder.encode(oldScope)) + ".json")
    }
    let prefix = scope.accountID.map { "account-" + $0.uuidString.lowercased() + "-" } ?? "location-"
    return Self(url: directory.appendingPathComponent(prefix + key + ".json"),
      legacyURL: directory.appendingPathComponent(id.uuidString.lowercased() + ".json"), accountlessURL: accountless)
  }

  /// Older files contain no location. Read them separately and never write them.
  func loadLegacy() throws -> [String: FolioDraft] {
    do {
      var copies: [String: FolioDraft] = [:]
      for (source, file) in [("workspace", legacyURL), ("accountless", accountlessURL)] {
        guard let file else { continue }
        for (id, draft) in try Self(url: file).load() { copies[source + ":" + id] = draft }
      }
      return copies
    }
    catch {
      throw WikiError.unavailable("이전 편집 복사본을 읽지 못해 자료함의 편집을 중지했습니다. 복사본은 그대로 보존했습니다. " + error.localizedDescription)
    }
  }

  func load() throws -> [String: FolioDraft] {
    guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    let data = try handle.read(upToCount: Self.maximumBytes + 1) ?? Data()
    guard data.count <= Self.maximumBytes else { throw Self.capacityError }
    return try JSONDecoder().decode([String: FolioDraft].self, from: data)
  }

  func write(_ drafts: [String: FolioDraft]) throws {
    let data = try JSONEncoder().encode(drafts.filter { $0.value.isDirty })
    guard data.count <= Self.maximumBytes else { throw Self.capacityError }
    try data.write(to: url, options: .atomic)
  }

  func loadKnowledge() throws -> KnowledgeRecovery {
    guard FileManager.default.fileExists(atPath: knowledgeURL.path) else { return .init() }
    do {
      let handle = try FileHandle(forReadingFrom: knowledgeURL)
      defer { try? handle.close() }
      let data = try handle.read(upToCount: Self.maximumBytes + 1) ?? Data()
      guard data.count <= Self.maximumBytes else { throw Self.knowledgeCapacityError }
      return try JSONDecoder().decode(KnowledgeRecovery.self, from: data).validated()
    } catch {
      throw WikiError.unavailable("지식 초안과 저장 결과를 읽지 못해 입력을 중지했습니다. 복구 파일은 그대로 보존했습니다. " + error.localizedDescription)
    }
  }

  func writeKnowledge(_ recovery: KnowledgeRecovery) throws {
    let data = try JSONEncoder().encode(recovery.validated())
    guard data.count <= Self.maximumBytes else { throw Self.knowledgeCapacityError }
    try data.write(to: knowledgeURL, options: .atomic)
  }

  private static var knowledgeCapacityError: WikiError {
    .unavailable("지식 초안·저장 작업이 16 MiB를 넘었습니다. 저장 결과를 확인하거나 초안을 정리해 주세요.")
  }

  private static var capacityError: WikiError {
    .unavailable("임시 편집이 16 MiB를 넘었습니다. 문서를 저장하거나 복사본을 공유해 주세요.")
  }
}
