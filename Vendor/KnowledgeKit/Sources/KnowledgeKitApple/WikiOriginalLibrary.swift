import Darwin
import Foundation
import FolioKnowledge

/// Exact imported bytes are canonical. Markdown notes and SQLite are rebuildable projections.
public struct WikiOriginalVersion: Codable, Equatable, Sendable {
  public let number: Int
  public let operationID: UUID
  public let filename: String
  public let sha256: String
  public let size: Int
  public let retainedAt: Date
  public let relativePath: String
  public let projectionPath: String
  public let projectionSHA256: String
  public let textIndexed: Bool
}

public struct WikiOriginalDocument: Codable, Equatable, Identifiable, Sendable {
  public let id: UUID
  public var versions: [WikiOriginalVersion]
  public var latest: WikiOriginalVersion { versions[versions.count - 1] }
}

public struct WikiPreparedOriginal: Sendable {
  public let operationID: UUID
  public let documentID: UUID
  public let version: WikiOriginalVersion
  public let duplicate: Bool
  public let workspaceID: UUID
  public let catalogRevision: String?
  public var sourceRoot: URL { URL(fileURLWithPath: rootPath).standardizedFileURL }
  let rootPath: String
  let bytes: Data
  let projection: Data
}

public struct WikiOriginalReceipt: Codable, Equatable, Sendable {
  public let operationID: UUID
  public let documentID: UUID
  public let version: WikiOriginalVersion
  public let duplicate: Bool
  public let idempotencyKeySHA256: String
  public let projectionUpdated: Bool
}

public struct WikiOriginalOperation: Sendable {
  public let state: WikiOperationStatus.State
  public let receipt: WikiOriginalReceipt?
}

/// A finite source-domain archive, not an agent or another execution authority.
/// Preparing and observing never create a workspace, catalog, index or operation.
public enum WikiOriginalLibrary {
  public static let maximumBytes = 32 * 1024 * 1024
  static let maximumCatalogBytes = 8 * 1024 * 1024
  static let directory = ".folio-originals"
  struct Catalog: Codable {
    var schema = 1
    let workspaceID: UUID
    var documents: [WikiOriginalDocument]
  }
  struct Intent: Codable {
    let operationID: UUID
    let documentID: UUID
    let version: WikiOriginalVersion
    let duplicate: Bool
    let idempotencyKeySHA256: String
  }

  public static func documents(at root: URL) throws -> [WikiOriginalDocument] {
    try catalog(at: root).value?.documents ?? []
  }

  public static func prepare(at root: URL, bytes: Data, filename: String,
    operationID: UUID, documentID: UUID? = nil, expectedVersion: Int? = nil, retainedVersion: Int? = nil
  ) throws -> WikiPreparedOriginal {
    try validateRoot(root)
    guard !bytes.isEmpty, bytes.count <= maximumBytes,
      !filename.isEmpty, filename.utf8.count <= 240,
      filename == URL(fileURLWithPath: filename).lastPathComponent,
      !filename.hasPrefix("."), !filename.contains("\\"),
      !filename.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
      throw WikiError.invalidSource("Expected a named, nonempty original of at most 32 MiB.")
    }
    let stored = try catalog(at: root)
    let existingIdentity = try identityIfPresent(root)
    guard stored.value?.workspaceID == nil || stored.value?.workspaceID == existingIdentity else { throw WikiError.changedSource }
    let identity = existingIdentity ?? UUID()
    let documents = stored.value?.documents ?? []
    let hash = SourceDigest.sha256(bytes)
    if documentID == nil, let found = documents.first(where: { $0.versions.contains { $0.sha256 == hash } }),
      let version = found.versions.first(where: { $0.sha256 == hash }) {
      _ = try original(at: root, documentID: found.id, version: version.number)
      return .init(operationID: operationID, documentID: found.id, version: version,
        duplicate: true, workspaceID: identity, catalogRevision: stored.revision,
        rootPath: root.standardizedFileURL.path, bytes: bytes, projection: Data())
    }
    let id = documentID ?? UUID()
    let previous = documents.first { $0.id == id }
    guard previous?.latest.number == expectedVersion,
      (previous?.versions.count ?? 0) < 256,
      previous != nil || documents.count < 10_000,
      retainedVersion == nil || (documentID != nil && retainedVersion == (expectedVersion ?? 0) + 1) else { throw WikiError.changedSource }
    if retainedVersion == nil, let version = previous?.latest, version.sha256 == hash {
      _ = try original(at: root, documentID: id, version: version.number)
      return .init(operationID: operationID, documentID: id, version: version,
        duplicate: true, workspaceID: identity, catalogRevision: stored.revision,
        rootPath: root.standardizedFileURL.path, bytes: bytes, projection: Data())
    }
    let number = (previous?.latest.number ?? 0) + 1
    let ext = URL(fileURLWithPath: filename).pathExtension.lowercased()
    let suffix = !ext.isEmpty && ext.utf8.count <= 12 && ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) ? "." + ext : ".bin"
    let path = "attachments/" + hash + suffix
    let projectionPath = "notes/original-\(id.uuidString.lowercased())-v\(number).md"
    let text = bytes.count <= 192 * 1024 ? String(data: bytes, encoding: .utf8) : nil
    let textIndexed = text != nil && bytes.count <= 192 * 1024 && !(text?.contains("\0") ?? true)
    let title = String(decoding: try JSONEncoder().encode(filename), as: UTF8.self)
    let projection = Data(("---\nid: \(operationID.uuidString.lowercased())\nkind: note\ntitle: \(title)\n---\n\n" +
      "[Original v\(number)](../\(path))\n\n" + (textIndexed ? text! : "Original retained. Full text is not indexed by this import.")).utf8)
    let version = WikiOriginalVersion(number: number, operationID: operationID, filename: filename,
      sha256: hash, size: bytes.count, retainedAt: Date(), relativePath: path,
      projectionPath: projectionPath, projectionSHA256: SourceDigest.sha256(projection), textIndexed: textIndexed)
    return .init(operationID: operationID, documentID: id, version: version,
      duplicate: false, workspaceID: identity, catalogRevision: stored.revision,
      rootPath: root.standardizedFileURL.path, bytes: bytes, projection: projection)
  }

  public static func original(at root: URL, documentID: UUID, version number: Int? = nil) throws -> Data {
    guard let document = try documents(at: root).first(where: { $0.id == documentID }),
      let version = number.flatMap({ n in document.versions.first { $0.number == n } }) ?? (number == nil ? document.latest : nil)
    else { throw WikiError.changedSource }
    let bytes = try CoordinatedFiles.read(root: root, path: version.relativePath, maximumBytes: maximumBytes)
    guard bytes.count == version.size, SourceDigest.sha256(bytes) == version.sha256 else { throw WikiError.changedSource }
    return bytes
  }

  public static func operation(at root: URL, operationID: UUID) throws -> WikiOriginalOperation {
    try validateRoot(root)
    let folder = root.appendingPathComponent(directory)
    let name = operationID.uuidString.lowercased()
    if let data = try optionalRead(folder, name + ".receipt.json", maximum: 65536) {
      let receipt = try JSONDecoder().decode(WikiOriginalReceipt.self, from: data)
      guard receipt.operationID == operationID else { throw WikiError.changedSource }
      guard let document = try documents(at: root).first(where: { $0.id == receipt.documentID }),
        document.versions.contains(receipt.version) else { throw WikiError.changedSource }
      _ = try original(at: root, documentID: receipt.documentID, version: receipt.version.number)
      return .init(state: .committed, receipt: receipt)
    }
    guard let data = try optionalRead(folder, name + ".intent.json", maximum: 65536) else {
      return .init(state: .notObserved, receipt: nil)
    }
    let intent = try JSONDecoder().decode(Intent.self, from: data)
    guard intent.operationID == operationID else { throw WikiError.changedSource }
    if !intent.duplicate,
      let document = try documents(at: root).first(where: { $0.id == intent.documentID }),
      document.versions.contains(intent.version) {
      _ = try original(at: root, documentID: intent.documentID, version: intent.version.number)
      return .init(state: .committed, receipt: .init(operationID: operationID,
        documentID: intent.documentID, version: intent.version, duplicate: false,
        idempotencyKeySHA256: intent.idempotencyKeySHA256, projectionUpdated: false))
    }
    return .init(state: .uncertain, receipt: nil)
  }

  static func validateRoot(_ root: URL) throws {
    guard root.isFileURL, root.path.hasPrefix("/"),
      root.standardizedFileURL.path == root.standardizedFileURL.resolvingSymlinksInPath().path else {
      throw WikiError.invalidPath("Original library must have an exact, non-symlink root.")
    }
  }
  static func identityIfPresent(_ root: URL) throws -> UUID? {
    guard let bytes = try optionalRead(root, "_workspace.md", maximum: 65536) else { return nil }
    return try WikiMarkdownParser.workspace(bytes: bytes).id
  }
  static func catalog(at root: URL) throws -> (value: Catalog?, revision: String?) {
    try validateRoot(root)
    guard let data = try optionalRead(root.appendingPathComponent(directory), "catalog.json", maximum: maximumCatalogBytes) else {
      let folder = root.appendingPathComponent(directory)
      if FileManager.default.fileExists(atPath: folder.path) {
        try validateRoot(folder)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        guard !names.contains(where: { $0.hasSuffix(".intent.json") || $0.hasSuffix(".receipt.json") }) else {
          throw WikiError.unavailable("Original catalog is missing. Existing originals and operation records were preserved; do not initialize an empty library.")
        }
      }
      return (nil, nil)
    }
    let value = try JSONDecoder().decode(Catalog.self, from: data)
    guard value.schema == 1, try identityIfPresent(root) == value.workspaceID, value.documents.count <= 10_000,
      Set(value.documents.map(\.id)).count == value.documents.count else { throw WikiError.changedSource }
    for document in value.documents {
      guard !document.versions.isEmpty, document.versions.count <= 256 else { throw WikiError.changedSource }
      for (offset, version) in document.versions.enumerated() {
        guard version.number == offset + 1, version.size > 0, version.size <= maximumBytes,
          version.sha256.count == 64, version.sha256.allSatisfy({ $0.isHexDigit && !$0.isUppercase }),
          version.relativePath.hasPrefix("attachments/" + version.sha256 + "."),
          try WikiPath.validate(version.relativePath) == version.relativePath,
          version.projectionPath == "notes/original-\(document.id.uuidString.lowercased())-v\(version.number).md" else {
          throw WikiError.changedSource
        }
      }
    }
    return (value, SourceDigest.sha256(data))
  }
  static func optionalRead(_ root: URL, _ name: String, maximum: Int) throws -> Data? {
    // Only ENOENT means absent. A symlink, unreadable file or damaged parent is not an empty library.
    do { return try CoordinatedFiles.read(root: root, path: name, maximumBytes: maximum) }
    catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT) { return nil }
    catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError { return nil }
  }
}

extension WikiWorkspace {
  /// Commits canonical bytes and version metadata before attempting a derived index.
  /// An intent without a verified commit is uncertain and cannot be dispatched again.
  public func executeOriginalImport(_ plan: WikiPreparedOriginal, idempotencyKey: String) async throws -> WikiOriginalReceipt {
    try requireOpen()
    guard plan.rootPath == root.path, plan.workspaceID == workspaceID,
      !idempotencyKey.isEmpty, idempotencyKey.utf8.count <= 256,
      SourceDigest.sha256(plan.bytes) == plan.version.sha256 else { throw WikiError.changedSource }
    let keyHash = SourceDigest.sha256(idempotencyKey)
    let folder = root.appendingPathComponent(WikiOriginalLibrary.directory)
    guard folder.standardizedFileURL.path == folder.resolvingSymlinksInPath().path else { throw WikiError.changedSource }
    try WikiLocalStorage.createDirectory(folder)
    let fd = Darwin.open(folder.appendingPathComponent(".writer.lock").path,
      O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, mode_t(0o600))
    guard fd >= 0 else { throw WikiError.changedSource }
    defer { _ = flock(fd, LOCK_UN); _ = Darwin.close(fd) }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
      flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw WikiError.unavailable("Original library is in use.") }
    let observed = try WikiOriginalLibrary.operation(at: root, operationID: plan.operationID)
    if let receipt = observed.receipt {
      guard receipt.idempotencyKeySHA256 == keyHash, receipt.documentID == plan.documentID,
        receipt.version == plan.version, receipt.duplicate == plan.duplicate else { throw WikiError.changedSource }
      return receipt
    }
    guard observed.state == .notObserved else { throw WikiError.unavailable("Original import outcome is uncertain. Do not replay it.") }
    let stored = try WikiOriginalLibrary.catalog(at: root)
    guard stored.revision == plan.catalogRevision else { throw WikiError.changedSource }
    try Task.checkCancellation()
    let name = plan.operationID.uuidString.lowercased()
    let intent = WikiOriginalLibrary.Intent(operationID: plan.operationID, documentID: plan.documentID,
      version: plan.version, duplicate: plan.duplicate, idempotencyKeySHA256: keyHash)
    try CoordinatedFiles.write(root: folder, path: name + ".intent.json", expectedRevision: nil,
      bytes: JSONEncoder().encode(intent), validateAccess: validateSourceAccess)
    if !plan.duplicate {
      if let existing = try WikiOriginalLibrary.optionalRead(root, plan.version.relativePath, maximum: WikiOriginalLibrary.maximumBytes) {
        guard existing == plan.bytes else { throw WikiError.changedSource }
      } else {
        try CoordinatedFiles.write(root: root, path: plan.version.relativePath, expectedRevision: nil,
          bytes: plan.bytes, validateAccess: validateSourceAccess)
      }
      var catalog = stored.value ?? .init(workspaceID: workspaceID, documents: [])
      if let index = catalog.documents.firstIndex(where: { $0.id == plan.documentID }) {
        guard catalog.documents[index].latest.number + 1 == plan.version.number else { throw WikiError.changedSource }
        catalog.documents[index].versions.append(plan.version)
      } else {
        guard plan.version.number == 1 else { throw WikiError.changedSource }
        catalog.documents.append(.init(id: plan.documentID, versions: [plan.version]))
      }
      let bytes = try JSONEncoder().encode(catalog)
      guard bytes.count <= WikiOriginalLibrary.maximumCatalogBytes else { throw WikiError.invalidSource("Original catalog exceeds its bound.") }
      try CoordinatedFiles.write(root: folder, path: "catalog.json", expectedRevision: stored.revision,
        bytes: bytes, maximumExistingBytes: WikiOriginalLibrary.maximumCatalogBytes, validateAccess: validateSourceAccess)
    }
    // The receipt attests the actual retained file, not just the accepted input or an index response.
    guard try WikiOriginalLibrary.original(at: root, documentID: plan.documentID, version: plan.version.number) == plan.bytes else {
      throw WikiError.changedSource
    }
    let receipt = WikiOriginalReceipt(operationID: plan.operationID, documentID: plan.documentID,
      version: plan.version, duplicate: plan.duplicate, idempotencyKeySHA256: keyHash, projectionUpdated: false)
    let receiptBytes = try JSONEncoder().encode(receipt)
    try CoordinatedFiles.write(root: folder, path: name + ".receipt.json", expectedRevision: nil,
      bytes: receiptBytes, validateAccess: validateSourceAccess)
    if plan.duplicate { return receipt }
    do {
      let edit = try await prepareEdit(relativePath: plan.version.projectionPath, expectedRevision: nil,
        range: nil, replacement: String(decoding: plan.projection, as: UTF8.self), operationID: plan.operationID)
      let write = try await execute(edit, idempotencyKey: idempotencyKey)
      guard write.idempotencyKeySHA256 == keyHash, write.sourceRevision == plan.version.projectionSHA256 else { return receipt }
      let indexed = WikiOriginalReceipt(operationID: receipt.operationID, documentID: receipt.documentID,
        version: receipt.version, duplicate: false, idempotencyKeySHA256: keyHash, projectionUpdated: write.projectionUpdated)
      try CoordinatedFiles.write(root: folder, path: name + ".receipt.json", expectedRevision: SourceDigest.sha256(receiptBytes),
        bytes: JSONEncoder().encode(indexed), validateAccess: validateSourceAccess)
      return indexed
    } catch { return receipt }
  }
}
