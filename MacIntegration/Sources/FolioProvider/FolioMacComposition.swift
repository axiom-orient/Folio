import FolioUI
import FolioCore

/// Compose the optional SEMI adapter with the shared application model.
@MainActor public enum FolioMacComposition {
  public static func makeModel(nearbyEnabled: Bool, migrateLegacyStorage: Bool,
    knowledgeSearchProviders: FolioKnowledgeSearchProviders? = nil) -> WikiAppModel {
    let connection = WikiMacConnection()
    return WikiAppModel(connectProvider: { service, status in
      await connection.connect(service: service, status: status)
    }, disconnectProvider: { await connection.disconnect() },
      nearbyEnabled: nearbyEnabled, migrateLegacyStorage: migrateLegacyStorage,
      knowledgeSearchProviders: knowledgeSearchProviders, knowledgeSuggestionProvider: FolioOnDeviceKnowledgeSuggestions())
  }
}
