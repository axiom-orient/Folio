import SwiftUI

/// Semantic colors for one view hierarchy. A host can provide a palette without using preferences.
public struct FolioPalette: Sendable {
  public let paper: Color
  public let surface: Color
  public let accent: Color
  public let onAccent: Color
  public let selection: Color
  public let text: Color
  public let muted: Color

  public init(paper: Color, surface: Color, accent: Color, onAccent: Color, selection: Color,
    text: Color = .primary, muted: Color = .secondary) {
    self.paper = paper; self.surface = surface; self.accent = accent; self.onAccent = onAccent
    self.selection = selection; self.text = text; self.muted = muted
  }
}

private enum Swatch: String, CaseIterable {
  case forest, ocean, clay
  var name: String { switch self { case .forest: "숲"; case .ocean: "바다"; case .clay: "노을" } }

  func palette(_ scheme: ColorScheme) -> FolioPalette {
    let dark = scheme == .dark
    let colors: (Int, Int, Int, Int)
    switch self {
    case .forest: colors = dark ? (0x111B18, 0x1D2B26, 0xA4DFC3, 0x2B493D) : (0xF6F8F4, 0xFFFFFF, 0x18614D, 0xDBEDE4)
    case .ocean: colors = dark ? (0x101923, 0x1D2A39, 0xA3CEFF, 0x293F5B) : (0xF2F6FC, 0xFFFFFF, 0x275FA4, 0xD9E8FC)
    case .clay: colors = dark ? (0x211917, 0x342723, 0xFFC0A0, 0x53342B) : (0xFBF6F0, 0xFFFCF9, 0x994322, 0xF8E1D2)
    }
    func rgb(_ value: Int) -> Color {
      Color(red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }
    return FolioPalette(paper: rgb(colors.0), surface: rgb(colors.1), accent: rgb(colors.2),
      onAccent: dark ? rgb(colors.0) : .white, selection: rgb(colors.3),
      text: dark ? rgb(0xF5F6F3) : rgb(0x212522), muted: dark ? rgb(0xBAC0BD) : rgb(0x595F5D))
  }
}

private struct PaletteKey: EnvironmentKey {
  static let defaultValue: FolioPalette? = nil
}

public extension EnvironmentValues {
  var folioPalette: FolioPalette {
    get { self[PaletteKey.self] ?? Swatch.forest.palette(colorScheme) }
    set { self[PaletteKey.self] = newValue }
  }
}

#if os(iOS)
private enum Brightness: String, CaseIterable {
  case system, light, dark
  var scheme: ColorScheme? { switch self { case .system: nil; case .light: .light; case .dark: .dark } }
  var name: String { switch self { case .system: "자동"; case .light: "밝게"; case .dark: "어둡게" } }
}

private struct AppearanceScope: ViewModifier {
  @AppStorage("Folio.theme") private var swatch = Swatch.forest
  @AppStorage("Folio.brightness") private var brightness = Brightness.system
  @Environment(\.colorScheme) private var system

  func body(content: Content) -> some View {
    let scheme = brightness.scheme ?? system
    let palette = swatch.palette(scheme)
    content.environment(\.folioPalette, palette).tint(palette.accent)
      .environment(\.colorScheme, scheme).preferredColorScheme(brightness.scheme)
  }
}

public extension View {
  /// Opt in once at the app root. Apps keep their own selections.
  func folioAppearance() -> some View { modifier(AppearanceScope()) }
}

public struct FolioAppearancePicker: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var system
  @AppStorage("Folio.theme") private var swatch = Swatch.forest
  @AppStorage("Folio.brightness") private var brightness = Brightness.system
  public init() {}

  public var body: some View {
    let scheme = brightness.scheme ?? system
    let palette = swatch.palette(scheme)
    VStack(spacing: 24) {
      HStack {
        Text("테마").font(.title2.bold()).accessibilityAddTraits(.isHeader)
        Spacer()
        Button("완료") { dismiss() }.frame(minHeight: 44).accessibilityIdentifier("folio.theme.done")
      }
      Picker("화면 밝기", selection: $brightness) {
        ForEach(Brightness.allCases, id: \.self) { mode in Text(mode.name).tag(mode) }
      }.pickerStyle(.segmented)
      HStack(spacing: 12) {
        ForEach(Swatch.allCases, id: \.self) { color in
          let sample = color.palette(scheme)
          Button { swatch = color } label: {
            VStack(spacing: 10) {
              Image(systemName: swatch == color ? "checkmark" : "circle.fill")
                .font(.body.bold()).foregroundStyle(swatch == color ? sample.onAccent : .clear)
                .frame(width: 36, height: 36).background(sample.accent, in: Circle())
              Text(color.name).font(.subheadline.weight(.medium))
            }
            .frame(maxWidth: .infinity).padding(.vertical, 14)
            .foregroundStyle(sample.text).background(sample.selection, in: RoundedRectangle(cornerRadius: 18))
            .overlay { if swatch == color { RoundedRectangle(cornerRadius: 18).stroke(sample.accent, lineWidth: 2) } }
          }.buttonStyle(.plain).accessibilityLabel(color.name)
            .accessibilityAddTraits(swatch == color ? .isSelected : []).accessibilityIdentifier("folio.theme." + color.rawValue)
        }
      }
    }
    .padding(24).tint(palette.accent).presentationBackground(palette.paper)
    .presentationDetents([.height(330), .large]).presentationDragIndicator(.visible)
    .environment(\.colorScheme, scheme)
  }
}
#endif

enum FolioTheme {
  static func typeName(_ type: String?) -> String {
    switch type {
    case "project": "프로젝트"
    case "technology": "기술"
    case "project_hub": "프로젝트 모음"
    case "resource": "참고 자료"
    case "area": "분야"
    case "personal": "개인 자료"
    case "moc": "목차"
    case "project-draft": "기획 초안"
    case "research": "리서치"
    case "collection": "자료 모음"
    case "document", nil: "문서"
    case .some(let value): value
    }
  }
}

/// An open book for reading and writing, with a bookmark for keeping useful documents.
/// The app icon renderer uses this same two-page silhouette at every size.
struct FolioBrandMark: View {
  var body: some View {
    FolioBookShape().fill(style: FillStyle(eoFill: true))
      .aspectRatio(1.6, contentMode: .fit).accessibilityHidden(true)
  }
}
struct FolioBookShape: Shape {
  func path(in rect: CGRect) -> Path {
    var path = Path()
    path.move(to: CGPoint(x: 4, y: 6))
    path.addCurve(to: CGPoint(x: 29.5, y: 9), control1: CGPoint(x: 14, y: 2), control2: CGPoint(x: 21, y: 4))
    path.addLine(to: CGPoint(x: 29.5, y: 37))
    path.addCurve(to: CGPoint(x: 4, y: 34), control1: CGPoint(x: 20, y: 32), control2: CGPoint(x: 13, y: 30))
    path.closeSubpath()

    path.move(to: CGPoint(x: 34.5, y: 9))
    path.addCurve(to: CGPoint(x: 60, y: 6), control1: CGPoint(x: 43, y: 4), control2: CGPoint(x: 51, y: 2))
    path.addLine(to: CGPoint(x: 60, y: 34))
    path.addCurve(to: CGPoint(x: 34.5, y: 37), control1: CGPoint(x: 51, y: 30), control2: CGPoint(x: 44, y: 32))
    path.closeSubpath()

    // Negative space keeps the bookmark legible in the icon and monochrome UI mark.
    path.move(to: CGPoint(x: 45, y: 8))
    path.addLine(to: CGPoint(x: 52, y: 8))
    path.addLine(to: CGPoint(x: 52, y: 22))
    path.addLine(to: CGPoint(x: 48.5, y: 18.5))
    path.addLine(to: CGPoint(x: 45, y: 22))
    path.closeSubpath()

    return path.applying(CGAffineTransform(scaleX: rect.width / 64, y: rect.height / 40))
      .applying(CGAffineTransform(translationX: rect.minX, y: rect.minY))
  }
}
