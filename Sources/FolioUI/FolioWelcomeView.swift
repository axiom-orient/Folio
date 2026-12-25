import SwiftUI

struct FolioWelcomeView: View {
  let openLibrary: () -> Void
  @Environment(\.folioPalette) private var palette
  var body: some View {
    ContentUnavailableView {
      Label { Text("열린 자료함이 없습니다") } icon: {
        FolioBrandMark().frame(width: 64, height: 44).foregroundStyle(palette.accent)
      }
    } actions: {
      Button("자료함 열기", action: openLibrary)
        .buttonStyle(.borderedProminent)
        .accessibilityIdentifier("library-picker")
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
