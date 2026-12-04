import Testing
import FolioAgentHost

@Suite struct FolioMCPArgumentsTests {
  @Test func writeAccessRequiresAnExplicitFixedLaunchOption() throws {
    let readOnly = try #require(try FolioHostOptions.server(["--workspace", "/tmp/Folio Source"]))
    #expect(!readOnly.allowsWrites)
    #expect(readOnly.workspace?.path == "/tmp/Folio Source")
    let writable = try #require(try FolioHostOptions.server(["--workspace", "/tmp/Folio Source", "--allow-writes"]))
    #expect(writable.allowsWrites)
    let cloud = try #require(try FolioHostOptions.server(["--workspace", "/tmp/Folio Source", "--icloud-container", "iCloud.fixture"]))
    #expect(cloud.iCloudContainer == "iCloud.fixture")
    #expect(throws: FolioAgentError.self) { try FolioHostOptions.server(["--workspace", "relative"]) }
    #expect(throws: FolioAgentError.self) {
      try FolioHostOptions.server(["--workspace", "/tmp/first", "--workspace", "/tmp/second"])
    }
  }
}
