import FolioReadingIntegration
import FolioUI
import FolioSemanticModels
import FolioMCPAppUI
import SwiftUI

@main
struct FolioIOSApp: App {
  @Environment(\.scenePhase) private var scenePhase
  @UIApplicationDelegateAdaptor(WikiIOSLifecycle.self) private var delegate
  @State private var model: WikiAppModel
  @State private var connection = FolioAppConnection()
  init() {
    let model = WikiAppModel(knowledgeSearchProviders: .init(
      embedding: MultilingualE5Embedding(), relevance: MultilingualMiniLMRelevance()))
    installReading(in: model)
    _model = State(initialValue: model); delegate.model = model
  }
  var body: some Scene { WindowGroup("Folio") {
    WikiRootView(model: model).folioAppConnection(model: model, connection: connection, appScenePhase: scenePhase).folioAppearance()
  } }
}
