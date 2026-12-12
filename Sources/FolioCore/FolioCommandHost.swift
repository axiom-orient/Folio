import FolioOntology
import Foundation
import FolioKnowledge
import FolioKnowledgeApple

/// Composition only: the host selects root/files; the shared commands retain domain authority.
@MainActor public final class FolioCommandHost: FolioCommandService {
  private struct Bootstrap: Codable {
    let version: Int
    let target: String
    let action: String
    let name: String?
    let fileID: String?
    let inputRevision: String?
    var workspaceID: UUID?
    var completed: Bool
  }
  private let configuration: FolioConfiguration
  private let sourceRoot: URL
  private let access: FolioKnowledgeToolAccess
  private let producerID: String
  private let origin: KnowledgeProvenance.Origin
  private let location: FolioSourceLocation
  private let session: FolioSession
  private let bootstrapResources = FolioCommandResources()
  private let bootstrapDirectory: URL
  private var tools: FolioKnowledgeTools?
  private var mountFailure: String?
  private var working = false
  private var opened = false
  private var bootstrapOwner: FolioRecoveryStore?

  public init(configuration: FolioConfiguration, sourceRoot: URL, access: FolioKnowledgeToolAccess,
    producerID: String, origin: KnowledgeProvenance.Origin = .modelProposal, location: FolioSourceLocation = .local) throws {
    guard sourceRoot.isFileURL, sourceRoot.path.hasPrefix("/") else { throw FolioError.invalidConfiguration }
    let root = sourceRoot.standardizedFileURL.resolvingSymlinksInPath()
    _ = try FolioStatePaths(configuration: configuration, sourceRoot: root)
    _ = try KnowledgeProvenance(origin: origin, providerID: producerID, inputDigest: String(repeating: "0", count: 64)).validated()
    self.configuration = configuration; self.sourceRoot = root; self.access = access
    self.producerID = producerID; self.origin = origin; self.location = location
    session = FolioSession(configuration: configuration)
    bootstrapDirectory = configuration.stateDirectory.appendingPathComponent("CommandBootstrap/" + SourceDigest.sha256(configuration.namespace + "\0" + root.path), isDirectory: true)
    try bootstrapResources.configure(directory: bootstrapDirectory.appendingPathComponent("Resources", isDirectory: true))
  }

  public static func catalogue(access: FolioKnowledgeToolAccess = .readOnly) -> [FolioKnowledgeToolDescriptor] {
    FolioKnowledgeTools.catalogue(access: access)
  }
  public var descriptors: [FolioKnowledgeToolDescriptor] { Self.catalogue(access: access) }

  public func open() async throws {
    try configuration.sourceAccess.validate()
    opened = true
    guard FileManager.default.fileExists(atPath: sourceRoot.path) else { return }
    do {
      try await session.openWorkspace(at: sourceRoot, location: location)
      tools = try session.knowledgeTools(access: access, producerID: producerID, origin: origin)
      try tools?.ensureCommandResources()
      mountFailure = nil
    } catch is CancellationError { throw CancellationError() }
    catch { mountFailure = error.localizedDescription; tools = nil }
  }
  public func close() async throws {
    opened = false
    try await session.close()
    tools = nil
  }
  public func admitInputFile(_ url: URL) throws -> String {
    guard opened else { throw FolioError.noWorkspace }
    try configuration.sourceAccess.validate()
    let id: String
    if let tools { try tools.ensureCommandResources(); id = try tools.commandResources.admitInputFile(url) }
    else { id = try bootstrapResources.admitInputFile(url) }
    try configuration.sourceAccess.validate()
    return id
  }
  public func artifactURL(id: String) throws -> URL {
    guard let tools else { throw FolioError.noWorkspace }
    try tools.ensureCommandResources()
    return try tools.commandResources.artifactURL(id: id)
  }
  public func beginInput(name: String, size: Int, sha256: String) throws -> String {
    try inputResources().beginInput(name: name, size: size, sha256: sha256)
  }
  public func appendInput(id: String, offset: Int, data: Data) throws -> Int {
    try inputResources().appendInput(id: id, offset: offset, data: data)
  }
  public func finishInput(id: String) throws -> String { try inputResources().finishInput(id: id) }
  public func abortInput(id: String) throws { try inputResources().abortInput(id: id) }
  private func inputResources() throws -> FolioCommandResources {
    guard opened else { throw FolioError.noWorkspace }
    try configuration.sourceAccess.validate()
    guard access == .readWrite else { throw WikiError.unavailable("호스트가 파일 전송 권한을 부여하지 않았습니다.") }
    if let tools { try tools.ensureCommandResources(); return tools.commandResources }
    return bootstrapResources
  }

  public func call(_ name: String, argumentsJSON: String) async throws -> FolioKnowledgeToolResult {
    do {
      guard opened else { throw FolioError.noWorkspace }
      try configuration.sourceAccess.validate()
      guard let descriptor = Self.catalogue(access: .readWrite).first(where: { $0.name == name }) else {
        throw WikiError.invalidSource("알 수 없는 제품 명령입니다.")
      }
      if !descriptor.readOnly, access != .readWrite {
        return try response(name, ["ok": false, "error": ["code": "readOnly", "message": "호스트가 쓰기 권한을 부여하지 않았습니다."]], isError: true)
      }
      if name == "folio_workspace", let intent = try loadBootstrap(), !intent.completed {
        _ = try KnowledgeToolInput(argumentsJSON, allowed: [])
        return try response(name, ["ok": true, "status": "uncertain", "workspaceState": "needsReview",
          "workspaceID": intent.workspaceID?.uuidString.lowercased() as Any? ?? NSNull(), "sourceChanged": false])
      }
      if name != "folio_workspace_create", name != "folio_workspace_import", let tools { return try await tools.call(name, argumentsJSON: argumentsJSON) }
      guard !working else { throw FolioError.busy }
      working = true; defer { working = false; bootstrapOwner = nil }
      let body: [String: Any]
      switch name {
      case "folio_input":
        body = try inputResources().inputCommand(argumentsJSON)
      case "folio_workspace":
        _ = try KnowledgeToolInput(argumentsJSON, allowed: [])
        let intent = try loadBootstrap()
        let exists = FileManager.default.fileExists(atPath: sourceRoot.path)
        body = ["ok": true, "status": exists && intent?.completed != true ? "uncertain" : "completed",
          "workspaceState": exists ? "needsReview" : "absent", "workspaceID": intent?.workspaceID?.uuidString.lowercased() as Any? ?? NSNull(),
          "diagnostic": mountFailure as Any? ?? NSNull(), "sourceChanged": false]
      case "folio_workspace_create", "folio_workspace_import":
        guard access == .readWrite else { throw WikiError.unavailable("호스트가 자료함 생성 권한을 부여하지 않았습니다.") }
        try validateBootstrapDestination()
        let input = try KnowledgeToolInput(argumentsJSON,
          allowed: name == "folio_workspace_create" ? ["name"] : ["fileID"],
          required: name == "folio_workspace_create" ? ["name"] : ["fileID"])
        let requestedName = try input.string("name", maximum: 512, required: name == "folio_workspace_create")
        let fileID = try input.string("fileID", maximum: 36)
        // The workspace does not yet have a recovery scope. Reuse the existing
        // cross-process owner before reading/replacing its bootstrap intent.
        bootstrapOwner = try FolioRecoveryStore(directory: bootstrapDirectory,
          scope: SourceDigest.sha256(configuration.namespace + "\0" + sourceRoot.path))
        var resource = tools?.commandResources ?? bootstrapResources
        let revision: String?
        if let fileID {
          let metadata: [String: Any]
          do { metadata = try resource.inputDescriptor(id: fileID) }
          catch {
            resource = bootstrapResources
            metadata = try resource.inputDescriptor(id: fileID)
          }
          guard let value = metadata["revision"] as? String else { throw FolioError.recoveryDamaged }
          revision = value
        } else { revision = nil }
        if let previous = try loadBootstrap() {
          if FileManager.default.fileExists(atPath: sourceRoot.path) {
            guard previous.action == name, previous.name == requestedName,
              previous.inputRevision == revision else { throw WikiError.conflict("기존 자료함 준비를 보존했습니다. 원래 결과를 먼저 확인해 주세요.") }
            guard previous.completed, let expected = previous.workspaceID,
              try WikiWorkspace.identity(at: sourceRoot) == expected else {
              body = ["ok": true, "status": "uncertain", "workspaceState": "needsReview", "sourceChanged": true]
              return try response(name, body)
            }
            return try response(name, ["ok": true, "status": "observed", "workspaceID": expected.uuidString.lowercased(), "sourceChanged": false])
          }
        }
        guard !FileManager.default.fileExists(atPath: sourceRoot.path) else { throw WikiError.conflict("기존 목적지는 덮어쓰지 않습니다.") }
        var intent = Bootstrap(version: 1, target: SourceDigest.sha256(sourceRoot.path), action: name,
          name: requestedName, fileID: fileID, inputRevision: revision,
          workspaceID: name == "folio_workspace_create" ? UUID() : nil, completed: false)
        try saveBootstrap(intent)
        do {
          if name == "folio_workspace_create" {
            try FolioSession.createWorkspace(at: sourceRoot, name: requestedName!, workspaceID: intent.workspaceID!)
          } else {
            intent.workspaceID = try WikiWorkspaceAccess.restoreArchive(from: resource.inputURL(id: fileID!), to: sourceRoot)
          }
          intent.completed = true; try saveBootstrap(intent)
        } catch is CancellationError { throw CancellationError() }
        catch {
          if FileManager.default.fileExists(atPath: sourceRoot.path) {
            return try response(name, ["ok": true, "status": "uncertain", "workspaceState": "needsReview", "diagnostic": error.localizedDescription])
          }
          throw error
        }
        try await open()
        body = ["ok": true, "status": name == "folio_workspace_create" ? "created" : "imported",
          "workspaceID": intent.workspaceID!.uuidString.lowercased(), "sourceChanged": true]
      default: throw FolioError.noWorkspace
      }
      return try response(name, body)
    } catch is CancellationError { throw CancellationError() }
    catch {
      let code: String
      switch error {
      case WikiError.invalidSource, WikiError.invalidPath, FolioError.invalidConfiguration: code = "invalidInput"
      case WikiError.changedSource, FolioError.changedSource: code = "changedSource"
      case WikiError.conflict: code = "conflict"
      case FolioError.accountUnavailable: code = "accessUnavailable"
      case FolioError.busy, FolioError.stateInUse: code = "busy"
      default: code = "unavailable"
      }
      return try response(name, ["ok": false, "error": ["code": code, "message": error.localizedDescription]], isError: true)
    }
  }
  private func response(_ command: String, _ body: [String: Any], isError: Bool = false) throws -> FolioKnowledgeToolResult {
    try FolioCommandResponse.make(command: command, body: body, namespace: configuration.namespace,
      workspaceID: session.snapshot?.id, isError: isError)
  }
  private func validateBootstrapDestination() throws {
    guard case .local = location else { throw WikiError.unavailable("iCloud 연결은 기존 자료함만 사용합니다. 새 자료함은 호스트가 선택한 로컬 목적지에서 만들어 주세요.") }
    var parent = sourceRoot.deletingLastPathComponent()
    while !FileManager.default.fileExists(atPath: parent.path) {
      let next = parent.deletingLastPathComponent()
      guard next.path != parent.path else { throw FolioError.invalidConfiguration }
      parent = next
    }
    let values = try parent.resourceValues(forKeys: [.isDirectoryKey, .isUbiquitousItemKey])
    guard values.isDirectory == true else { throw FolioError.invalidConfiguration }
    guard values.isUbiquitousItem != true else { throw FolioError.accountUnavailable }
  }
  private func loadBootstrap() throws -> Bootstrap? {
    let file = bootstrapDirectory.appendingPathComponent("workspace.json")
    guard FileManager.default.fileExists(atPath: file.path) else { return nil }
    guard file.standardizedFileURL.path == file.resolvingSymlinksInPath().path else { throw FolioError.recoveryDamaged }
    let data = try Data(contentsOf: file)
    guard data.count <= 65_536 else { throw FolioError.recoveryDamaged }
    let value = try JSONDecoder().decode(Bootstrap.self, from: data)
    guard value.version == 1, value.target == SourceDigest.sha256(sourceRoot.path) else { throw FolioError.recoveryDamaged }
    return value
  }
  private func saveBootstrap(_ value: Bootstrap) throws {
    guard bootstrapDirectory.standardizedFileURL.path == bootstrapDirectory.resolvingSymlinksInPath().path else { throw FolioError.recoveryDamaged }
    try WikiLocalStorage.createDirectory(bootstrapDirectory)
    try JSONEncoder().encode(value).write(to: bootstrapDirectory.appendingPathComponent("workspace.json"), options: .atomic)
  }
}
