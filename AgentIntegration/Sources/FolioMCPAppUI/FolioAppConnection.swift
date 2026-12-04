import Foundation
import FolioCore
import FolioMCPBridge
import FolioMCPConnection
import FolioOCR
import FolioUI
import Observation
import SwiftUI

/// App-level composition, shared by all windows. No MCP dependency enters the
/// product UI or SDK, and a source lease outlives every admitted command.
@MainActor @Observable public final class FolioAppConnection: FolioAppCommandLifetime {
  public private(set) var enabled = false
  public private(set) var allowsWriting = false
  public private(set) var status = "연결 꺼짐"
  public private(set) var profileURL: URL?
  public private(set) var error: String?
  public private(set) var isChanging = false
  private var available = true
  private var scopeID: String?
  private var generation = 0
  @ObservationIgnored private var profile: FolioMCPPairingProfile?
  @ObservationIgnored private var gate: FolioSourceAccess?
  @ObservationIgnored private var host: FolioCommandHost?
  @ObservationIgnored private var server: FolioMCPConnectionServer?
  @ObservationIgnored private var starting: Task<Void, Never>?
  @ObservationIgnored private var startingID: UUID?
  @ObservationIgnored private var stopping: Task<Void, Never>?

  public init() {}

  public func revoke() {
    gate?.revoke(); gate = nil
    generation += 1; starting?.cancel()
    let server = self.server, host = self.host, previous = stopping
    self.server = nil; self.host = nil
    stopping = Task {
      await previous?.value
      await server?.stop()
      try? await host?.close()
    }
    if enabled { status = "일시 중단" }
  }

  public func drain() async {
    let pending = starting, pendingID = startingID
    await pending?.value
    if startingID == pendingID { starting = nil; startingID = nil }
    await stopping?.value
  }

  public func synchronize(model: WikiAppModel) async {
    model.commandLifetime = self
    guard enabled, available, model.hasOpenWorkspace else { return }
    if starting != nil || server != nil { return }
    await stopping?.value
    guard enabled, available, model.hasOpenWorkspace, starting == nil, server == nil else { return }
    do {
      let source = try model.commandSource(defaultCloudContainerIdentifier: "iCloud.com.axient.Folio")
      if let scopeID, scopeID != source.scopeID {
        source.access.revoke()
        enabled = false
        await disable()
        error = "자료함이나 계정이 바뀌어 연결을 껐습니다."
        return
      }
      scopeID = source.scopeID; gate = source.access
      if profile == nil { profile = try .generate() }
      let profile = profile!, ticket = generation
      status = "연결 준비 중…"; error = nil
      let id = UUID()
      let task = Task<Void, Never> { [weak self] in await self?.start(source: source, profile: profile, ticket: ticket) }
      startingID = id; starting = task
      await task.value
      if startingID == id { starting = nil; startingID = nil }
    } catch {
      gate?.revoke(); gate = nil
      status = "연결할 수 없음"; self.error = error.localizedDescription
    }
  }

  private func start(source: FolioAppCommandSource, profile: FolioMCPPairingProfile, ticket: Int) async {
    var opened: FolioCommandHost?
    var listener: FolioMCPConnectionServer?
    do {
      let state = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
        appropriateFor: nil, create: true).appendingPathComponent("Folio/CommandHosts", isDirectory: true)
      let configuration = try FolioConfiguration(stateDirectory: state,
        namespace: "com.folio.peer", sourceAccess: source.access, knowledgeSearchProviders: source.searchProviders,
        pdfOCRProvider: FolioPaddleOCR())
      let host = try FolioCommandHost(configuration: configuration, sourceRoot: source.root,
        access: allowsWriting ? .readWrite : .readOnly, producerID: "folio.peer", origin: .automation, location: source.location)
      opened = host
      try await host.open(); try Task.checkCancellation()
      let readiness = try await host.call("folio_workspace", argumentsJSON: "{}")
      let identity = try JSONSerialization.jsonObject(with: Data(readiness.json.utf8)) as? [String: Any]
      guard identity?["workspaceState"] as? String == "ready",
        identity?["workspaceID"] as? String == source.workspaceID.uuidString.lowercased() else { throw FolioError.noWorkspace }
      let server = try FolioMCPConnectionServer(server: FolioMCPBridge.server(for: host), profile: profile)
      listener = server
      _ = try await server.start(); try Task.checkCancellation()
      guard ticket == generation, enabled, available else { throw CancellationError() }
      let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FolioConnection-" + profile.id.uuidString.lowercased(), isDirectory: true)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      let file = folder.appendingPathComponent("Folio-connection.json")
      guard FileManager.default.createFile(atPath: file.path, contents: try JSONEncoder().encode(profile), attributes: [.posixPermissions: 0o600]) else { throw FolioError.recoveryDamaged }
      #if os(iOS)
      try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: file.path)
      #endif
      self.host = host; self.server = server; profileURL = file; status = "연결 가능"
    } catch {
      source.access.revoke()
      await listener?.stop(); try? await opened?.close()
      if ticket == generation {
        status = enabled ? "연결할 수 없음" : "연결 꺼짐"
        if !(error is CancellationError) { self.error = error.localizedDescription }
      }
    }
  }

  public func setEnabled(_ value: Bool, model: WikiAppModel) async {
    guard !isChanging else { return }
    isChanging = true; defer { isChanging = false }
    enabled = value; error = nil
    if value { await synchronize(model: model) }
    else { await disable() }
  }

  private func disable() async {
    revoke(); await drain(); starting = nil
    profile = nil; scopeID = nil; allowsWriting = false; status = "연결 꺼짐"
    removeSharedProfile()
  }

  public func setWriting(_ value: Bool, model: WikiAppModel) async {
    guard !isChanging, allowsWriting != value else { return }
    isChanging = true; defer { isChanging = false }
    revoke(); await drain(); starting = nil
    allowsWriting = value; profile = nil; removeSharedProfile()
    if enabled { await synchronize(model: model) }
  }

  public func setAvailable(_ value: Bool, model: WikiAppModel) async {
    guard !Task.isCancelled else { return }
    available = value
    if value { await synchronize(model: model) }
    else { revoke(); await drain(); starting = nil }
  }

  private func removeSharedProfile() {
    if let profileURL { try? FileManager.default.removeItem(at: profileURL.deletingLastPathComponent()) }
    profileURL = nil
  }
}

extension View {
  /// Pass the App's aggregate scenePhase when a connection is shared by windows.
  public func folioAppConnection(model: WikiAppModel, connection: FolioAppConnection,
    appScenePhase: ScenePhase? = nil) -> some View {
    modifier(FolioAppConnectionPresentation(model: model, connection: connection, appScenePhase: appScenePhase))
  }
}

private struct FolioAppConnectionPresentation: ViewModifier {
  let model: WikiAppModel
  let connection: FolioAppConnection
  let appScenePhase: ScenePhase?
  @Environment(\.scenePhase) private var scenePhase
  @State private var presented = false
  private struct Lifetime: Hashable { let generation: Int; let ready: Bool; let foreground: Bool }
  func body(content: Content) -> some View {
    content
      .environment(\.folioAppConnectionAction, { presented = true })
      .task(id: Lifetime(generation: model.commandSourceGeneration, ready: model.hasOpenWorkspace,
        foreground: (appScenePhase ?? scenePhase) != .background)) {
        await connection.setAvailable((appScenePhase ?? scenePhase) != .background, model: model)
      }
      .sheet(isPresented: $presented) { connectionSheet }
  }
  private var connectionSheet: some View {
    NavigationStack {
      Form {
        Section {
          LabeledContent("자료함", value: model.snapshot?.workspace.name ?? "열린 자료함 없음")
          Toggle("앱 연결", isOn: Binding(get: { connection.enabled }, set: { value in
            Task { await connection.setEnabled(value, model: model) }
          })).disabled(!model.hasOpenWorkspace || connection.isChanging)
          if connection.enabled {
            LabeledContent("상태", value: connection.status)
            Toggle("쓰기 허용", isOn: Binding(get: { connection.allowsWriting }, set: { value in
              Task { await connection.setWriting(value, model: model) }
            })).disabled(connection.isChanging)
            if let url = connection.profileURL {
              ShareLink("연결 파일 공유", item: url)
            }
          }
        } footer: {
          Text("연결 파일을 가진 앱이 이 자료함을 사용할 수 있습니다. Folio를 열어 둔 동안 연결됩니다.")
        }
        if let error = connection.error {
          Section {
            Text(error).foregroundStyle(.secondary)
            if connection.enabled {
              Button("다시 연결") { Task { await connection.synchronize(model: model) } }
            }
          }
        }
      }
      .formStyle(.grouped).navigationTitle("앱 연결")
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("닫기") { presented = false } } }
    }
    #if os(macOS)
    .frame(width: 430, height: 380)
    #else
    .presentationDetents([.medium, .large])
    #endif
  }
}
