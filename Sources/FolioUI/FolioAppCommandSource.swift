import Foundation
import FolioCore
import FolioKnowledge
import SwiftUI
#if os(iOS)
import UIKit
#endif

private struct FolioAppConnectionActionKey: EnvironmentKey {
  static let defaultValue: (@MainActor @Sendable () -> Void)? = nil
}
extension EnvironmentValues {
  public var folioAppConnectionAction: (@MainActor @Sendable () -> Void)? {
    get { self[FolioAppConnectionActionKey.self] }
    set { self[FolioAppConnectionActionKey.self] = newValue }
  }
}

/// Application composition must stop admitted commands before releasing the
/// selected source's security scope. The UI itself has no transport dependency.
@MainActor public protocol FolioAppCommandLifetime: AnyObject {
  func revoke()
  func drain() async
}

public struct FolioAppCommandSource: Sendable {
  public let workspaceID: UUID
  public let root: URL
  public let location: FolioSourceLocation
  public let access: FolioSourceAccess
  public let scopeID: String
  public let searchProviders: FolioKnowledgeSearchProviders?
}

extension WikiAppModel {
  public var commandSourceGeneration: Int { workspaceGeneration }
  public var commandLifetime: (any FolioAppCommandLifetime)? {
    get { session.commandLifetime }
    set { session.commandLifetime = newValue }
  }
  /// Revokes external commands without discarding the application's Class C
  /// source access, selection or drafts during a normal device lock.
  public func revokeCommandAccess() { session.revokeCommandAccess() }
  public func commandSource(defaultCloudContainerIdentifier: String) throws -> FolioAppCommandSource {
    #if os(iOS)
    guard UIApplication.shared.applicationState != .background, UIApplication.shared.isProtectedDataAvailable else {
      throw FolioError.accountUnavailable
    }
    #endif
    guard hasOpenWorkspace, let root = openedSourceRoot, let id = snapshot?.workspace.id,
      let location else { throw FolioError.noWorkspace }
    let sourceLocation: FolioSourceLocation
    let accountID: UUID?
    switch location {
    case .managedCloud(let container, _):
      sourceLocation = .iCloud(containerIdentifier: container ?? defaultCloudContainerIdentifier)
      guard let token = FileManager.default.ubiquityIdentityToken else { throw FolioError.accountUnavailable }
      accountID = try FolioCore.FolioCloudIdentity.accountID(for: token, directory: FolioDraftRepository.storageDirectory())
    case .localManaged, .externalMac: sourceLocation = .local; accountID = nil
    }
    let gate = FolioSourceAccess()
    session.commandAdmissions.removeAll { $0.isRevoked }
    session.commandAdmissions.append(gate)
    return .init(workspaceID: id, root: root, location: sourceLocation, access: gate,
      scopeID: SourceDigest.sha256(root.path + "\0" + id.uuidString + "\0" + (accountID?.uuidString ?? "local")),
      searchProviders: session.knowledgeSearchProviders)
  }
}
