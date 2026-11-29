import Foundation
import FolioKnowledge
import FolioKnowledgeApple
import PDFKit
import SwiftUI

/// Renders the selected document while its window continues to own navigation.
struct WikiDocumentReaderView: View {
  let model: WikiAppModel
  @Bindable var window: WikiWindowState
  let document: WikiDocument
  let draft: WikiAppModel.Draft?
  let activity: String?
  let contentInset: CGFloat
  let onReview: () -> Void
  @Environment(\.colorScheme) private var scheme
  @ScaledMetric(relativeTo: .title) private var titleSize = 28.0
  @ScaledMetric(relativeTo: .body) private var bodySize = 17.0

  private func header(_ document: WikiDocument) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(document.title).font(.system(size: titleSize, weight: .semibold)).textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
      if let activity {
        Text(activity).font(.callout).foregroundStyle(FolioTheme.muted(scheme))
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
      .padding(.top, 24).id(document.id)
  }

  var body: some View {
    if let path = WikiAttachmentImport.unmodifiedPDFPath(in: document) {
      WikiDocumentPDFReaderView(model: model, window: window, note: document, path: path)
    } else {
      let titleSectionID = document.sections.first { $0.headingPath == [document.title] }?.id
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 24) {
          header(document)
          if let draft, draft.isDirty, draft.revision != document.revision {
            WikiStaleDraftBanner(onReview: onReview)
          }
            ForEach(document.sections) { section in
              // A metadata-only note can contain a projected whole-source section.
              let readableSource = section.range.startLine == 1
                ? FolioEditorContent(source: section.sourceText).body : section.sourceText
              WikiMarkdownReader(source: readableSource, titleToOmit:
                section.id == titleSectionID ? document.title : nil)
                .equatable()
                .font(.system(size: bodySize)).lineSpacing(6)
                .environment(\.openURL, OpenURLAction { url in
                  if url.scheme == nil {
                    Task { await model.openMarkdownLink(url.relativeString, from: document, in: window) }; return .handled
                  }
                  if ["folio", "sourcewiki"].contains(url.scheme?.lowercased() ?? "") {
                    Task { await model.openLink(url, in: window) }; return .handled
                  }
                  return ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
                })
                .frame(maxWidth: .infinity, alignment: .leading).id(section.id)
            }
        }.scrollTargetLayout().frame(maxWidth: 720, alignment: .leading)
          .foregroundStyle(FolioTheme.text(scheme))
          .padding(.horizontal, contentInset).padding(.bottom, 32).frame(maxWidth: .infinity)
      }
      .scrollPosition(id: Binding<String?>(get: { window.readingAnchors[document.id] },
        set: { if let id = $0 { window.readingAnchors[document.id] = id } }), anchor: .top)
      .onChange(of: window.selectedSectionID) { _, _ in applySelectedSection(document) }
      .id(document.id)
    }
  }

  private func applySelectedSection(_ document: WikiDocument) {
    if let id = window.selectedSectionID, document.sections.contains(where: { $0.id == id }) {
      window.readingAnchors[document.id] = id
    }
  }

}

/// Displays only the workspace's bounded, original-byte preview copy.
/// Reading and page changes never give PDFKit a source URL or writing authority.
private struct WikiDocumentPDFReaderView: View {
  let model: WikiAppModel
  let window: WikiWindowState
  let note: WikiDocument
  let path: String
  @State private var pdf: PDFDocument?
  @State private var error: String?
  @State private var loadedRequest: Request?
  private struct Request: Hashable {
    let generation: Int
    let revision: String
    let open: Bool
  }
  private var request: Request {
    .init(generation: model.workspaceGeneration, revision: note.revision, open: model.hasOpenWorkspace)
  }

  var body: some View {
    Group {
      if let pdf, let page = pdf.page(at: min(window.pdfReadingPages[note.id] ?? 0, max(0, pdf.pageCount - 1))) {
        FolioKnowledgePDFCanvas(document: pdf, page: page, bounds: [])
          .accessibilityIdentifier("document-pdf-reader")
      } else if let error {
        ContentUnavailableView("원문을 열지 못했습니다", systemImage: "doc.richtext", description: Text(error))
      } else { ProgressView("원문 여는 중…") }
    }
    .safeAreaInset(edge: .top, spacing: 0) {
      Text(note.title).font(.headline).lineLimit(2)
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 8)
        .background(.background).accessibilityAddTraits(.isHeader)
    }
    .task(id: request) {
      pdf = nil; error = nil; loadedRequest = nil
      let captured = request
      guard captured.open, let workspace = model.workspace else {
        error = "자료함을 다시 열어 주세요."; return
      }
      do {
        let url = try await workspace.previewAttachment(relativePath: path)
        try Task.checkCancellation()
        guard captured == request else { return }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard let document = PDFDocument(data: data), document.pageCount > 0 else {
          throw WikiError.unavailable("PDF 페이지를 읽지 못했습니다.")
        }
        loadedRequest = captured; pdf = document
      } catch is CancellationError {} catch {
        if captured == request { self.error = error.localizedDescription }
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: .PDFViewPageChanged)) { notification in
      guard loadedRequest == request, model.hasOpenWorkspace,
        let view = notification.object as? PDFView, let pdf, view.document === pdf,
        let page = view.currentPage else { return }
      let index = pdf.index(for: page)
      if index >= 0 && index < pdf.pageCount { window.pdfReadingPages[note.id] = index }
    }
  }
}

struct WikiStaleDraftBanner: View {
  let onReview: () -> Void
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("새 변경을 받았습니다. 저장할 때 함께 확인합니다.")
        .foregroundStyle(FolioTheme.text(scheme)).fixedSize(horizontal: false, vertical: true)
      Button("원문 버전 확인", action: onReview)
    }
    .font(.callout).padding(12).frame(maxWidth: .infinity, alignment: .leading)
    .background(FolioTheme.accent(scheme).opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
  }
}
