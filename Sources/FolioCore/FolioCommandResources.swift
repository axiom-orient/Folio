import CryptoKit
import Darwin
import Foundation
import FolioKnowledge
import FolioKnowledgeApple

/// Host-admitted private snapshots. A model receives opaque IDs, never local-file authority.
@MainActor final class FolioCommandResources {
  private struct Envelope: Codable { let version: Int; let scope: String; let id: String; let kind: String; let digest: String; let data: Data }
  private struct StoredFile: Codable { let name: String; let path: String; let revision: String; let size: Int; let mimeType: String; let trustedSelection: Bool }
  private struct Upload: Codable { let name: String; let size: Int; let revision: String; var written: Int }
  private struct StoredReview: Codable { let notePath: String; let noteRevision: String; let evidence: WikiKnowledgeEvidence; let originID: String; let candidatesDigest: String }
  private struct Stamp: Equatable { let device: UInt64; let inode: UInt64; let size: Int64; let seconds: Int64; let nanoseconds: Int64 }
  private var directory: URL?
  private var verified: [String: Stamp] = [:]
  private let maximumFile = 256 * 1024 * 1024

  private func reserve(_ bytes: Int) throws {
    guard bytes >= 0, bytes <= maximumFile else { throw FolioError.recoveryDamaged }
    let root = try base(create: false)
    guard FileManager.default.fileExists(atPath: root.path) else { return }
    guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { throw FolioError.recoveryDamaged }
    var total = 0, count = 0
    for case let file as URL in files {
      var info = stat()
      guard lstat(file.path, &info) == 0 else { throw FolioError.recoveryDamaged }
      if info.st_mode & S_IFMT == S_IFDIR { continue }
      guard info.st_mode & S_IFMT == S_IFREG, info.st_size >= 0, info.st_size <= maximumFile,
        count < 10_000, Int(info.st_size) <= 1024 * 1024 * 1024 - total - bytes else {
        throw WikiError.unavailable("호스트의 임시 파일 보관 한도에 도달했습니다. 진행 중인 전송과 내보내기를 정리해 주세요.")
      }
      total += Int(info.st_size); count += 1
    }
  }
  private func slot(_ kind: String, id: String) throws -> URL {
    let folder = try base(create: true).appendingPathComponent(kind + "/" + id, isDirectory: true)
    guard folder.standardizedFileURL.path == folder.resolvingSymlinksInPath().path else { throw FolioError.recoveryDamaged }
    try WikiLocalStorage.createDirectory(folder)
    return folder
  }

  func configure(directory: URL) throws {
    let canonical = directory.standardizedFileURL.resolvingSymlinksInPath()
    guard canonical.path == directory.standardizedFileURL.path,
      self.directory == nil || self.directory?.path == canonical.path else { throw FolioError.changedSource }
    self.directory = canonical
  }
  private func base(create: Bool) throws -> URL {
    guard let directory else { throw FolioError.noWorkspace }
    guard directory.standardizedFileURL.path == directory.resolvingSymlinksInPath().path else { throw FolioError.recoveryDamaged }
    if create { try WikiLocalStorage.createDirectory(directory) }
    return directory
  }
  private func identifier(_ id: String) throws -> String {
    guard let value = UUID(uuidString: id) else { throw WikiError.invalidSource("유효한 파일·근거 handle을 사용해 주세요.") }
    return value.uuidString.lowercased()
  }
  private func metadataURL(_ id: String, create: Bool) throws -> URL {
    let folder = try base(create: create).appendingPathComponent("Records", isDirectory: true)
    guard folder.standardizedFileURL.path == folder.resolvingSymlinksInPath().path else { throw FolioError.recoveryDamaged }
    if create { try WikiLocalStorage.createDirectory(folder) }
    return folder.appendingPathComponent(try identifier(id) + ".json")
  }
  private func save<T: Encodable>(_ value: T, id: String, kind: String, replacing: Bool = false) throws {
    let payload = try JSONEncoder().encode(value)
    let root = try base(create: true)
    let bytes = try JSONEncoder().encode(Envelope(version: 1, scope: SourceDigest.sha256(root.path), id: id,
      kind: kind, digest: SourceDigest.sha256(payload), data: payload))
    guard bytes.count <= 512 * 1024 else { throw FolioError.recoveryDamaged }
    let destination = try metadataURL(id, create: true)
    if FileManager.default.fileExists(atPath: destination.path) {
      guard replacing, destination.standardizedFileURL.path == destination.resolvingSymlinksInPath().path else { throw FolioError.recoveryDamaged }
    }
    let stage = destination.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString + ".tmp")
    defer { try? FileManager.default.removeItem(at: stage) }
    guard FileManager.default.createFile(atPath: stage.path, contents: bytes, attributes: [.posixPermissions: 0o600]) else { throw FolioError.recoveryDamaged }
    let writer = try FileHandle(forWritingTo: stage); try writer.synchronize(); try writer.close()
    guard Darwin.rename(stage.path, destination.path) == 0 else { throw FolioError.recoveryDamaged }
  }
  private func load<T: Decodable>(_ id: String, kind: String, as type: T.Type) throws -> T {
    let id = try identifier(id), url = try metadataURL(id, create: false)
    let fd = Darwin.open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
    guard fd >= 0 else { throw WikiError.unavailable("이 자료함의 파일·근거 handle을 다시 준비해 주세요.") }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true); defer { try? handle.close() }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= 512 * 1024 else { throw FolioError.recoveryDamaged }
    let bytes = try handle.read(upToCount: 512 * 1024 + 1) ?? Data()
    guard bytes.count <= 512 * 1024 else { throw FolioError.recoveryDamaged }
    let envelope = try JSONDecoder().decode(Envelope.self, from: bytes)
    guard envelope.version == 1, envelope.scope == SourceDigest.sha256(try base(create: false).path),
      envelope.id == id, envelope.kind == kind, SourceDigest.sha256(envelope.data) == envelope.digest else { throw FolioError.recoveryDamaged }
    return try JSONDecoder().decode(type, from: envelope.data)
  }
  private func stamp(_ fd: Int32) throws -> Stamp {
    var value = stat()
    guard fstat(fd, &value) == 0, value.st_mode & S_IFMT == S_IFREG, value.st_size >= 0, value.st_size <= maximumFile else { throw FolioError.recoveryDamaged }
    return .init(device: UInt64(value.st_dev), inode: UInt64(value.st_ino), size: Int64(value.st_size),
      seconds: Int64(value.st_mtimespec.tv_sec), nanoseconds: Int64(value.st_mtimespec.tv_nsec))
  }
  private func snapshot(_ selected: URL, kind: String, mimeType: String) throws -> (String, StoredFile) {
    guard selected.isFileURL, selected.path.hasPrefix("/") else { throw WikiError.invalidSource("호스트에서 파일을 선택해 주세요.") }
    let name = selected.lastPathComponent
    guard !name.isEmpty, !name.hasPrefix("."), name.utf8.count <= 512, !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw WikiError.invalidSource("파일 이름을 확인해 주세요.") }
    let id = UUID().uuidString.lowercased()
    let folder = try slot(kind, id: id)
    let target = folder.appendingPathComponent(name)
    var complete = false
    defer { if !complete { try? FileManager.default.removeItem(at: folder) } }
    let scoped = selected.startAccessingSecurityScopedResource(); defer { if scoped { selected.stopAccessingSecurityScopedResource() } }
    var coordinationError: NSError?
    var outcome: Result<StoredFile, Error>?
    NSFileCoordinator().coordinate(readingItemAt: selected, options: [], error: &coordinationError) { actual in
      outcome = Result {
        let fd = Darwin.open(actual.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw WikiError.unavailable("선택한 파일을 읽을 수 없습니다.") }
        let reader = FileHandle(fileDescriptor: fd, closeOnDealloc: true); defer { try? reader.close() }
        let before = try stamp(fd)
        try reserve(Int(before.size))
        guard FileManager.default.createFile(atPath: target.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw FolioError.recoveryDamaged }
        let writer = try FileHandle(forWritingTo: target); defer { try? writer.close() }
        var digest = SHA256(), count = 0
        while let bytes = try reader.read(upToCount: 65_536), !bytes.isEmpty {
          try Task.checkCancellation()
          guard bytes.count <= maximumFile - count else { throw WikiError.invalidSource("파일은 256 MiB 이하만 사용할 수 있습니다.") }
          count += bytes.count; digest.update(data: bytes); try writer.write(contentsOf: bytes)
        }
        guard try stamp(fd) == before, count == before.size else { throw FolioError.changedSource }
        try writer.synchronize()
        return .init(name: name, path: kind + "/" + id + "/" + name,
          revision: digest.finalize().map { String(format: "%02x", $0) }.joined(), size: count, mimeType: mimeType, trustedSelection: true)
      }
    }
    if let coordinationError { throw coordinationError }
    guard let outcome else { throw WikiError.unavailable("파일 읽기가 허용되지 않았습니다.") }
    let stored = try outcome.get()
    try save(stored, id: id, kind: kind)
    complete = true
    return (id, stored)
  }
  func admitInputFile(_ url: URL) throws -> String { try snapshot(url, kind: "Inputs", mimeType: "application/octet-stream").0 }
  func registerArtifact(_ url: URL, mimeType: String) throws -> [String: Any] {
    let (id, file) = try snapshot(url, kind: "Artifacts", mimeType: mimeType)
    return descriptor(id, file)
  }
  private func descriptor(_ id: String, _ file: StoredFile) -> [String: Any] {
    ["id": id, "name": file.name, "size": file.size, "mimeType": file.mimeType, "revision": file.revision]
  }
  private func fileURL(_ id: String, kind: String) throws -> URL {
    let id = try identifier(id), file = try load(id, kind: kind, as: StoredFile.self)
    guard file.path == kind + "/" + id + "/" + file.name, URL(fileURLWithPath: file.name).lastPathComponent == file.name else { throw FolioError.recoveryDamaged }
    let url = try base(create: false).appendingPathComponent(try WikiPath.validate(file.path))
    guard url.standardizedFileURL.path == url.resolvingSymlinksInPath().path else { throw FolioError.recoveryDamaged }
    let fd = Darwin.open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
    guard fd >= 0 else { throw FolioError.recoveryDamaged }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true); defer { try? handle.close() }
    let current = try stamp(fd)
    guard current.size == file.size else { throw FolioError.recoveryDamaged }
    if verified[id] != current {
      var digest = SHA256()
      while let bytes = try handle.read(upToCount: 65_536), !bytes.isEmpty { try Task.checkCancellation(); digest.update(data: bytes) }
      guard digest.finalize().map({ String(format: "%02x", $0) }).joined() == file.revision, try stamp(fd) == current else { throw FolioError.recoveryDamaged }
      verified[id] = current
    }
    return url
  }
  func inputURL(id: String) throws -> URL { try fileURL(id, kind: "Inputs") }
  func inputDescriptor(id: String) throws -> [String: Any] { descriptor(id, try load(id, kind: "Inputs", as: StoredFile.self)) }
  func inputIsHostSelected(id: String) throws -> Bool { try load(id, kind: "Inputs", as: StoredFile.self).trustedSelection }
  func artifactURL(id: String) throws -> URL { try fileURL(id, kind: "Artifacts") }
  func readArtifact(id: String, offset: Int = 0, length: Int = 65_536) throws -> [String: Any] {
    guard offset >= 0, (1...131_072).contains(length) else { throw WikiError.invalidSource("파일 읽기 범위를 확인해 주세요.") }
    let file = try load(id, kind: "Artifacts", as: StoredFile.self)
    guard offset <= file.size else { throw WikiError.invalidSource("파일 끝을 넘을 수 없습니다.") }
    let reader = try FileHandle(forReadingFrom: artifactURL(id: id)); defer { try? reader.close() }
    try reader.seek(toOffset: UInt64(offset))
    let bytes = try reader.read(upToCount: length) ?? Data()
    return ["ok": true, "artifact": descriptor(id, file), "offset": offset, "data": bytes.base64EncodedString(),
      "encoding": "base64", "nextOffset": offset + bytes.count, "complete": offset + bytes.count == file.size]
  }
  func rememberEvidence(_ evidence: WikiKnowledgeEvidence) throws -> String {
    let id = try stableIdentifier(evidence)
    if FileManager.default.fileExists(atPath: try metadataURL(id, create: false).path) {
      guard try resolveEvidence(id) == evidence else { throw FolioError.recoveryDamaged }
      return id
    }
    try save(evidence, id: id, kind: "Evidence"); return id
  }
  func resolveEvidence(_ id: String) throws -> WikiKnowledgeEvidence { try load(id, kind: "Evidence", as: WikiKnowledgeEvidence.self) }
  func rememberOCRReview(_ review: WikiOCRCitationMigrationReview, notePath: String, noteRevision: String) throws -> String {
    let value = StoredReview(notePath: notePath, noteRevision: noteRevision, evidence: review.origin.evidence,
      originID: review.origin.id, candidatesDigest: try candidateDigest(review.candidates))
    let id = try stableIdentifier(value)
    if FileManager.default.fileExists(atPath: try metadataURL(id, create: false).path) {
      let stored = try load(id, kind: "OCRReview", as: StoredReview.self)
      guard try stableIdentifier(stored) == id else { throw FolioError.recoveryDamaged }
      return id
    }
    try save(value, id: id, kind: "OCRReview"); return id
  }
  private func stableIdentifier<T: Encodable>(_ value: T) throws -> String {
    let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
    let bytes = Array(SHA256.hash(data: try encoder.encode(value)).prefix(16))
    return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
      bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15])).uuidString.lowercased()
  }
  func resolveOCRReview(_ id: String, session: FolioSession) async throws -> WikiOCRCitationMigrationReview {
    let stored = try load(id, kind: "OCRReview", as: StoredReview.self)
    guard case .pdf(let page, _, _, _, _) = stored.evidence.location,
      let origin = try await session.savedAppleOCRCitation(notePath: stored.notePath, noteRevision: stored.noteRevision,
        attachmentPath: stored.evidence.source.relativePath, pageIndex: page, evidenceID: stored.evidence.id), origin.id == stored.originID else { throw FolioError.changedSource }
    let review = try await session.reviewOCRCitationMigration(origin)
    guard try candidateDigest(review.candidates) == stored.candidatesDigest else { throw FolioError.changedSource }
    return review
  }
  private func candidateDigest(_ evidence: [WikiKnowledgeEvidence]) throws -> String {
    let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
    return SourceDigest.sha256(try encoder.encode(evidence))
  }

  func beginInput(name: String, size: Int, sha256: String) throws -> String {
    guard size >= 0, size <= maximumFile, !name.isEmpty, !name.hasPrefix("."), name.utf8.count <= 512,
      URL(fileURLWithPath: name).lastPathComponent == name, !name.contains("/"), !name.contains("\\"),
      !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
      sha256.utf8.count == 64, sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw WikiError.invalidSource("파일 이름·크기·SHA256을 확인해 주세요.") }
    let id = UUID().uuidString.lowercased()
    try reserve(size)
    let folder = try slot("Inputs", id: id)
    guard FileManager.default.createFile(atPath: folder.appendingPathComponent(name).path, contents: Data(), attributes: [.posixPermissions: 0o600]) else { throw FolioError.recoveryDamaged }
    do { try save(Upload(name: name, size: size, revision: sha256, written: 0), id: id, kind: "Upload") }
    catch { try? FileManager.default.removeItem(at: folder); throw error }
    return id
  }
  private func uploadURL(_ id: String, _ upload: Upload) throws -> URL {
    let id = try identifier(id)
    guard URL(fileURLWithPath: upload.name).lastPathComponent == upload.name, !upload.name.hasPrefix(".") else { throw FolioError.recoveryDamaged }
    let url = try base(create: false).appendingPathComponent("Inputs/" + id + "/" + upload.name)
    guard url.standardizedFileURL.path == url.resolvingSymlinksInPath().path else { throw FolioError.recoveryDamaged }
    return url
  }
  func appendInput(id: String, offset: Int, data: Data) throws -> Int {
    let id = try identifier(id)
    var upload = try load(id, kind: "Upload", as: Upload.self)
    guard offset >= 0, !data.isEmpty, data.count <= 65_536, offset <= upload.size, data.count <= upload.size - offset else { throw WikiError.invalidSource("파일 전송 범위를 확인해 주세요.") }
    let fd = Darwin.open(try uploadURL(id, upload).path, O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
    guard fd >= 0 else { throw FolioError.recoveryDamaged }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true); defer { try? file.close() }
    let current = try stamp(fd)
    guard current.size <= upload.size else { throw FolioError.recoveryDamaged }
    if offset < current.size {
      guard offset + data.count <= current.size else { throw WikiError.conflict("이미 전송한 구간과 겹칩니다.") }
      try file.seek(toOffset: UInt64(offset))
      guard try file.read(upToCount: data.count) == data else { throw WikiError.conflict("이미 전송한 구간의 내용이 다릅니다.") }
    } else {
      guard offset == current.size else { throw WikiError.conflict("앞선 파일 구간부터 전송해 주세요.") }
      try reserve(data.count)
      try file.seekToEnd(); try file.write(contentsOf: data); try file.synchronize()
    }
    upload.written = Int(try stamp(fd).size)
    try save(upload, id: id, kind: "Upload", replacing: true)
    return upload.written
  }
  func finishInput(id: String) throws -> String {
    let id = try identifier(id)
    let upload: Upload
    do { upload = try load(id, kind: "Upload", as: Upload.self) }
    catch {
      if (try? inputURL(id: id)) != nil { return id }
      throw error
    }
    let fd = Darwin.open(try uploadURL(id, upload).path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
    guard fd >= 0 else { throw FolioError.recoveryDamaged }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true); defer { try? file.close() }
    let before = try stamp(fd)
    guard before.size == upload.size else { throw WikiError.conflict("파일 전송이 끝나지 않았습니다.") }
    var digest = SHA256()
    while let bytes = try file.read(upToCount: 65_536), !bytes.isEmpty { try Task.checkCancellation(); digest.update(data: bytes) }
    guard digest.finalize().map({ String(format: "%02x", $0) }).joined() == upload.revision, try stamp(fd) == before else { throw WikiError.changedSource }
    let stored = StoredFile(name: upload.name, path: "Inputs/" + id + "/" + upload.name, revision: upload.revision,
      size: upload.size, mimeType: "application/octet-stream", trustedSelection: false)
    try save(stored, id: id, kind: "Inputs", replacing: true)
    return id
  }
  func abortInput(id: String) throws {
    let id = try identifier(id), upload = try load(id, kind: "Upload", as: Upload.self)
    let folder = try uploadURL(id, upload).deletingLastPathComponent()
    try FileManager.default.removeItem(at: folder)
    try FileManager.default.removeItem(at: metadataURL(id, create: false))
  }
  func inputCommand(_ json: String) throws -> [String: Any] {
    let input = try KnowledgeToolInput(json, allowed: ["action", "name", "size", "sha256", "uploadID", "offset", "dataBase64"],
      required: ["action"], maximumBytes: 128 * 1024)
    let action = try input.string("action", maximum: 16, required: true)!
    func integer(_ key: String) throws -> Int {
      guard case .number(let raw)? = input.fields[key], let value = Int(raw) else { throw WikiError.invalidSource("파일 크기·위치를 확인해 주세요.") }
      return value
    }
    switch action {
    case "begin":
      _ = try KnowledgeToolInput(json, allowed: ["action", "name", "size", "sha256"], required: ["action", "name", "size", "sha256"])
      let id = try beginInput(name: input.string("name", maximum: 512, required: true)!, size: integer("size"),
        sha256: input.string("sha256", maximum: 64, required: true)!)
      return ["ok": true, "status": "prepared", "uploadID": id, "sourceChanged": false]
    case "append":
      _ = try KnowledgeToolInput(json, allowed: ["action", "uploadID", "offset", "dataBase64"], required: ["action", "uploadID", "offset", "dataBase64"], maximumBytes: 128 * 1024)
      guard let bytes = try Data(base64Encoded: input.string("dataBase64", maximum: 90_000, required: true)!) else { throw WikiError.invalidSource("base64 파일 구간을 확인해 주세요.") }
      let id = try input.string("uploadID", maximum: 36, required: true)!
      return ["ok": true, "status": "observed", "uploadID": id, "nextOffset": try appendInput(id: id, offset: integer("offset"), data: bytes), "sourceChanged": false]
    case "finish", "abort":
      _ = try KnowledgeToolInput(json, allowed: ["action", "uploadID"], required: ["action", "uploadID"])
      let id = try input.string("uploadID", maximum: 36, required: true)!
      if action == "finish" { return ["ok": true, "status": "completed", "fileID": try finishInput(id: id), "sourceChanged": false] }
      try abortInput(id: id)
      return ["ok": true, "status": "discarded", "uploadID": id, "sourceChanged": false]
    default: throw WikiError.invalidSource("지원하지 않는 파일 전송 작업입니다.")
    }
  }
}
