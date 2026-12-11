import FolioUI
import FolioCore

/// The standalone application has no SEMI connection provider.
@MainActor public enum FolioMacComposition {
  public static func makeModel(nearbyEnabled: Bool, migrateLegacyStorage: Bool,
    knowledgeSearchProviders: FolioKnowledgeSearchProviders? = nil) -> WikiAppModel {
    WikiAppModel(nearbyEnabled: nearbyEnabled, migrateLegacyStorage: migrateLegacyStorage,
      knowledgeSearchProviders: knowledgeSearchProviders, knowledgeSuggestionProvider: FolioOnDeviceKnowledgeSuggestions())
  }
}
