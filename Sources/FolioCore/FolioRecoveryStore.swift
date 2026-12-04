import Darwin
import Foundation
import FolioKnowledge
import FolioKnowledgeApple

struct SDKPendingSave: Codable, Equatable {
  let operationID: UUID
  let text: String
  let resultRevision: String
}

struct SDKDraft: Codable, Equatable {
  let id: String
  var title: String
  let path: String
  var text: String
  var original: String
  var revision: String
  var pending: SDKPendingSave?
  var isDirty: Bool { text != original }
  var document: FolioDocument { .init(id: id, title: title, relativePath: path, revision: revision) }
}

/// One process/session owns each recovery file. A failed checkpoint never replaces
/// the in-memory edit. Atomic replacement precedes publication to the session. No legacy paths are inspected.
final class FolioRecoveryStore {
  private struct File: Codable {
    let version: Int
    let scope: String
    let drafts: [String: SDKDraft]
  }
  private struct ToolFile: Codable {
    let version: Int
    let scope: String
    let id: UUID
    let digest: String
    let data: Data
  }
  private struct ToolEntry {
    let id: UUID
    let size: Int
  }
  private let lock: Int32
  private let url: URL
  private let scope: String
  private static let limit = 16 * 1024 * 1024
  private static let toolPayloadLimit = 2 * 1024 * 1024
  private static let toolFileLimit = 3 * 1024 * 1024

  init(directory: URL, scope: String) throws {
    try WikiLocalStorage.createDirectory(directory)
    self.scope = scope
    url = directory.appendingPathComponent("drafts-v1.json")
    let descriptor = Darwin.open(directory.appendingPathComponent(".session.lock").path,
      O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, mode_t(0o600))
    guard descriptor >= 0 else { throw FolioError.recoveryDamaged }
    var info = stat()
    guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
      flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
      _ = Darwin.close(descriptor); throw FolioError.stateInUse
    }
    lock = descriptor
  }

  deinit { _ = flock(lock, LOCK_UN); _ = Darwin.close(lock) }

  func load() throws -> [String: SDKDraft] {
    let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
    if fd < 0 {
      if errno == ENOENT { return [:] }
      throw FolioError.recoveryDamaged
    }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? handle.close() }
    var info = stat()
    guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
      info.st_size <= Self.limit else { throw FolioError.recoveryDamaged }
    let data = try handle.read(upToCount: Self.limit + 1) ?? Data()
    guard data.count <= Self.limit else { throw FolioError.recoveryDamaged }
    let file = try JSONDecoder().decode(File.self, from: data)
    guard file.version == 1, file.scope == scope else { throw FolioError.recoveryDamaged }
    for (id, draft) in file.drafts {
      guard id == draft.id, try WikiPath.validate(draft.path) == draft.path,
        draft.path.hasPrefix("notes/"),
        SourceDigest.sha256(Data(draft.original.utf8)) == draft.revision else { throw FolioError.recoveryDamaged }
      if let pending = draft.pending, SourceDigest.sha256(Data(pending.text.utf8)) != pending.resultRevision {
        throw FolioError.recoveryDamaged
      }
    }
    return file.drafts
  }

  /// Retain the exact pending edit before an explicit user review replaces it.
  /// This archive is never replayed and the writer's original intent is untouched.
  func archivePending(_ draft: SDKDraft) throws {
    guard let pending = draft.pending else { throw FolioError.noChanges }
    let directory = url.deletingLastPathComponent().appendingPathComponent("ReviewedSaves", isDirectory: true)
    guard directory.standardizedFileURL.path == directory.resolvingSymlinksInPath().path else {
      throw FolioError.recoveryDamaged
    }
    try WikiLocalStorage.createDirectory(directory)
    let destination = directory.appendingPathComponent(pending.operationID.uuidString + ".json")
    let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
    let data = try encoder.encode(draft)
    guard data.count <= Self.limit else { throw FolioError.recoveryDamaged }
    try publish(data, to: destination, replacing: false)
  }

  func write(_ drafts: [String: SDKDraft]) throws {
    let file = File(version: 1, scope: scope, drafts: drafts.filter { $0.value.isDirty || $0.value.pending != nil })
    let data = try JSONEncoder().encode(file)
    guard data.count <= Self.limit else { throw FolioError.recoveryDamaged }
    try publish(data, to: url, replacing: true)
  }

  func knowledgeToolCheckpoint(_ id: UUID) throws -> Data? {
    guard let directory = try toolDirectory(create: false) else { return nil }
    let destination = toolURL(id, in: directory)
    let fd = Darwin.open(destination.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
    if fd < 0 {
      if errno == ENOENT { return nil }
      throw FolioError.recoveryDamaged
    }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? handle.close() }
    var info = stat()
    guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
      info.st_size >= 0, info.st_size <= Self.toolFileLimit else { throw FolioError.recoveryDamaged }
    let bytes = try handle.read(upToCount: Self.toolFileLimit + 1) ?? Data()
    guard bytes.count <= Self.toolFileLimit else { throw FolioError.recoveryDamaged }
    let file: ToolFile
    do { file = try JSONDecoder().decode(ToolFile.self, from: bytes) }
    catch { throw FolioError.recoveryDamaged }
    guard file.version == 1, file.scope == scope, file.id == id,
      file.data.count <= Self.toolPayloadLimit, SourceDigest.sha256(file.data) == file.digest else {
      throw FolioError.recoveryDamaged
    }
    return file.data
  }

  func storeKnowledgeToolCheckpoint(_ data: Data?, id: UUID) throws {
    guard data.map({ $0.count <= Self.toolPayloadLimit }) ?? true else { throw FolioError.recoveryDamaged }
    guard let directory = try toolDirectory(create: data != nil) else { return }
    let destination = toolURL(id, in: directory)
    // Never replace an existing checkpoint whose scope or integrity cannot be established.
    let previous = try knowledgeToolCheckpoint(id)
    guard let data else {
      if previous != nil, unlink(destination.path) != 0 { throw FolioError.recoveryDamaged }
      return
    }
    let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
    let bytes = try encoder.encode(ToolFile(version: 1, scope: scope, id: id,
      digest: SourceDigest.sha256(data), data: data))
    guard bytes.count <= Self.toolFileLimit else { throw FolioError.recoveryDamaged }
    let inventory = try toolEntries(in: directory)
    let oldSize = inventory.entries.first(where: { $0.id == id })?.size ?? 0
    guard bytes.count <= Self.limit - (inventory.total - oldSize) else { throw FolioError.recoveryDamaged }
    try publish(bytes, to: destination, replacing: true)
  }

  func knowledgeToolCheckpointIDs() throws -> (ids: [UUID], complete: Bool) {
    guard let directory = try toolDirectory(create: false) else { return ([], true) }
    let entries = try toolEntries(in: directory).entries.sorted { $0.id.uuidString < $1.id.uuidString }
    let ids = Array(entries.prefix(100).map(\.id))
    for id in ids { _ = try knowledgeToolCheckpoint(id) }
    return (ids, entries.count <= 100)
  }

  private func toolURL(_ id: UUID, in directory: URL) -> URL {
    directory.appendingPathComponent(id.uuidString.lowercased() + ".json")
  }

  private func toolDirectory(create: Bool) throws -> URL? {
    let directory = url.deletingLastPathComponent().appendingPathComponent("ToolPlans", isDirectory: true)
    guard directory.standardizedFileURL.path == directory.resolvingSymlinksInPath().path else {
      throw FolioError.recoveryDamaged
    }
    var info = stat()
    if lstat(directory.path, &info) != 0 {
      guard errno == ENOENT else { throw FolioError.recoveryDamaged }
      guard create else { return nil }
      try WikiLocalStorage.createDirectory(directory)
      guard lstat(directory.path, &info) == 0 else { throw FolioError.recoveryDamaged }
    }
    guard (info.st_mode & S_IFMT) == S_IFDIR else { throw FolioError.recoveryDamaged }
    return directory
  }

  private func toolEntries(in directory: URL) throws -> (entries: [ToolEntry], total: Int) {
    var entries: [ToolEntry] = []
    var total = 0
    for name in try FileManager.default.contentsOfDirectory(atPath: directory.path) {
      let path = directory.appendingPathComponent(name)
      var info = stat()
      guard lstat(path.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
        info.st_size >= 0, info.st_size <= Self.toolFileLimit else { throw FolioError.recoveryDamaged }
      let size = Int(info.st_size)
      guard size <= Self.limit - total else { throw FolioError.recoveryDamaged }
      total += size
      // Interrupted staging files and unrelated regular files consume the
      // storage budget, but cannot become ready plans or be replayed.
      guard name.hasSuffix(".json"), let id = UUID(uuidString: String(name.dropLast(5))),
        name == id.uuidString.lowercased() + ".json" else { continue }
      entries.append(.init(id: id, size: size))
    }
    return (entries, total)
  }

  /// Apply permissions before publication: no fallible chmod can report a
  /// failed checkpoint after the old recovery file has already been replaced.
  private func publish(_ data: Data, to destination: URL, replacing: Bool) throws {
    let directory = destination.deletingLastPathComponent()
    guard directory.standardizedFileURL.path == directory.resolvingSymlinksInPath().path else {
      throw FolioError.recoveryDamaged
    }
    let stage = directory.appendingPathComponent("." + UUID().uuidString + ".tmp")
    let fd = Darwin.open(stage.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, mode_t(0o600))
    guard fd >= 0 else { throw FolioError.recoveryDamaged }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? handle.close(); _ = unlink(stage.path) }
    try handle.write(contentsOf: data)
    try handle.synchronize()
    if replacing {
      var info = stat()
      let status = lstat(destination.path, &info)
      guard (status == 0 && (info.st_mode & S_IFMT) == S_IFREG) || (status != 0 && errno == ENOENT),
        rename(stage.path, destination.path) == 0 else { throw FolioError.recoveryDamaged }
    } else if link(stage.path, destination.path) != 0 {
      guard errno == EEXIST else { throw FolioError.recoveryDamaged }
      let existing = Darwin.open(destination.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
      guard existing >= 0 else { throw FolioError.recoveryDamaged }
      let reader = FileHandle(fileDescriptor: existing, closeOnDealloc: true)
      defer { try? reader.close() }
      var info = stat()
      guard fstat(existing, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
        info.st_size <= Self.limit,
        try reader.read(upToCount: Self.limit + 1) == data else { throw FolioError.recoveryDamaged }
    }
  }
}
