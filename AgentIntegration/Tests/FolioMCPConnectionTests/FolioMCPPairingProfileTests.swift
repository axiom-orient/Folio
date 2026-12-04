import Foundation
import Testing
@testable import FolioMCPConnection

struct FolioMCPPairingProfileTests {
  @Test func profileHasAnIndependentKeyAndRejectsMalformedImport() throws {
    let first = try FolioMCPPairingProfile.generate()
    let second = try FolioMCPPairingProfile.generate()
    #expect(first.secret.count == 32 && second.secret.count == 32)
    #expect(first.secret != second.secret && first.id != second.id)
    #expect(try JSONDecoder().decode(FolioMCPPairingProfile.self, from: JSONEncoder().encode(first)).id == first.id)
    #expect(throws: FolioMCPConnectionError.invalidProfile) { try FolioMCPPairingProfile(secret: Data(count: 31)) }
    var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(first)) as? [String: Any])
    json["version"] = 2
    #expect(throws: FolioMCPConnectionError.invalidProfile) {
      try JSONDecoder().decode(FolioMCPPairingProfile.self, from: JSONSerialization.data(withJSONObject: json))
    }
  }
}
