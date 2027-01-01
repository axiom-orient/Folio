import os

/// Host-owned admission for protected data, security-scoped URLs and account
/// transitions. Revocation is permanent: reopen using a new configuration/gate.
/// Invalidate BEFORE releasing access. An already committed write is reported
/// by its receipt; revocation cannot undo a durable source change.
public final class FolioSourceAccess: Sendable {
  private let revoked = OSAllocatedUnfairLock(initialState: false)
  public init() {}
  public func revoke() { revoked.withLock { $0 = true } }
  package var isRevoked: Bool { revoked.withLock { $0 } }
  func validate() throws {
    guard !isRevoked else { throw FolioError.accountUnavailable }
  }
}
