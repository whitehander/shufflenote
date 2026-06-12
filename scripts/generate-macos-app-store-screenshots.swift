import AppKit
import Foundation
import SwiftUI

struct MacShot {
  let file: String
  let eyebrow: String
  let title: String
  let subtitle: String
  let chips: [String]
  let accent: NSColor
  let background: NSColor
  let contentKind: ContentKind
}

enum ContentKind {
  case organizer
  case quickInput
  case settings
}

let macShots: [MacShot] = [
  MacShot(
    file: "01-writing.png",
    eyebrow: "Mac 작성",
    title: "키보드로 빠르게 쓰고\n목록은 자연스럽게 이어져요",
    subtitle: "현행 Mac 앱 화면을 기반으로, 메모와 Markdown 목록을 한곳에서 바로 정리합니다.",
    chips: ["실제 Mac 화면", "목록 자동 이어쓰기", "자동 저장"],
    accent: NSColor(calibratedRed: 0.20, green: 0.54, blue: 0.96, alpha: 1),
    background: NSColor(calibratedRed: 0.05, green: 0.07, blue: 0.10, alpha: 1),
    contentKind: .organizer
  ),
  MacShot(
    file: "02-organize.png",
    eyebrow: "빠른 입력",
    title: "작은 창으로 적고\n다시 정리하기",
    subtitle: "작업 흐름을 끊지 않고 떠오른 문장을 빠른 입력 창에 남깁니다.",
    chips: ["전역 단축키", "빠른 저장", "데스크톱 메모"],
    accent: NSColor(calibratedRed: 0.18, green: 0.68, blue: 0.48, alpha: 1),
    background: NSColor(calibratedRed: 0.04, green: 0.08, blue: 0.07, alpha: 1),
    contentKind: .quickInput
  ),
  MacShot(
    file: "03-sync.png",
    eyebrow: "iCloud 동기화",
    title: "iPhone과 Mac을\n같은 노트로 연결",
    subtitle: "설정에서 iCloud 동기화를 켜고 기기 사이에 같은 생각을 이어 봅니다.",
    chips: ["iCloud", "Mac App", "로컬 우선"],
    accent: NSColor(calibratedRed: 0.61, green: 0.44, blue: 0.96, alpha: 1),
    background: NSColor(calibratedRed: 0.06, green: 0.05, blue: 0.11, alpha: 1),
    contentKind: .settings
  ),
]

let repo = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let screenshotRoot = repo.appendingPathComponent("docs/app-store/assets/screenshots")
let rawRoot = screenshotRoot.appendingPathComponent("raw/macos")
let outputRoot = screenshotRoot.appendingPathComponent("macos")
let canvasSize = CGSize(width: 2880, height: 1800)
let marketingBackground = NSImage(contentsOf: repo.appendingPathComponent("docs/app-store/assets/source/marketing-background.png"))

@MainActor
func sampleNotes() -> [Note] {
  let contents = [
    """
    오늘 다시 볼 생각

    - 회의 중 나온 아이디어를 바로 적고
    - 나중에 셔플로 다시 꺼내보기
    - 계속 볼 문장만 가볍게 남기기
    """,
    """
    빠른 입력으로 남긴 메모

    메뉴 막대 단축키로 작은 창을 열고, 떠오른 문장을 지금 화면 위에서 바로 저장합니다.
    """,
    """
    iCloud 동기화 확인

    iPhone에서 적은 노트와 Mac에서 정리한 노트를 같은 흐름으로 이어 봅니다.
    """,
    """
    오래된 아이디어 조각

    당장 쓰지 않은 문장도 저장해 두면 셔플 중 다시 만날 수 있습니다.
    """,
    """
    다음 글감 후보

    좋아요가 쌓인 노트는 계속 위에 남겨 다시 읽습니다.
    """,
  ]
  let now = Int64(Date(timeIntervalSince1970: 1_780_412_000).timeIntervalSince1970 * 1000)

  return contents.enumerated().map { index, content in
    let counts = createCounts(for: content)
    return Note(
      id: "mac-screenshot-\(index)",
      content: content,
      createdAt: now - Int64(index * 80_000),
      updatedAt: now - Int64(index * 80_000),
      likeScore: [12, 8, 7, 5, 9][index],
      characterCount: counts.characters,
      wordCount: counts.words,
      quickInputX: nil,
      quickInputY: nil
    )
  }
}

@MainActor
func renderRawContent(for shot: MacShot) throws -> NSImage {
  let notes = sampleNotes()
  let defaultsName = "MacAppStoreScreenshot-\(UUID().uuidString)"
  let defaults = UserDefaults(suiteName: defaultsName)!
  defer {
    defaults.removePersistentDomain(forName: defaultsName)
  }

  let preferences = AppPreferences(defaults: defaults)
  let store = NoteStore(databaseURL: FileManager.default.temporaryDirectory
    .appendingPathComponent("shufflenote-mac-screenshot-\(UUID().uuidString)")
    .appendingPathComponent("shufflenote.db"))
  let cloudSyncController = CloudSyncController(store: store, preferences: preferences, serviceFactory: { nil })
  let selectedNote = notes[0]

  switch shot.contentKind {
  case .organizer:
    return try renderSwiftUIView(
      HStack(spacing: 0) {
        NoteListPane(
          notes: notes,
          selectedNoteID: selectedNote.id,
          focusNonce: 0,
          searchText: .constant(""),
          sortKey: .constant(.recent),
          settingsVisible: .constant(false),
          preferences: preferences,
          cloudSyncController: cloudSyncController,
          createNote: {},
          deleteSelectedNote: {},
          deleteNote: { _ in },
          selectNote: { _ in },
          openQuickInput: { _ in }
        )
        .frame(width: 310)

        EditorPane(
          note: selectedNote,
          draftContent: .constant(selectedNote.content),
          counts: createCounts(for: selectedNote.content),
          focusNonce: 0,
          deleteAction: {}
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      .font(.system(size: 13))
      .background(Color(nsColor: .windowBackgroundColor)),
      size: CGSize(width: 1220, height: 760)
    )
  case .quickInput:
    let draft = QuickInputDraft()
    draft.content = """
    바로 적어 둘 문장

    - 지금 보는 화면을 떠나지 않고
    - 작은 창에 아이디어만 먼저 남기기
    - 나중에 메인 창에서 다시 정리하기
    """
    return try renderSwiftUIView(
      QuickInputView(draft: draft, preferences: preferences),
      size: CGSize(width: 760, height: 500)
    )
  case .settings:
    return try renderSwiftUIView(
      SettingsModalView(preferences: preferences, cloudSyncController: cloudSyncController)
        .frame(width: 520)
        .padding(26)
        .background(Color(nsColor: .windowBackgroundColor)),
      size: CGSize(width: 620, height: 620)
    )
  }
}

@MainActor
func renderSwiftUIView<Content: View>(_ view: Content, size: CGSize) throws -> NSImage {
  let hostingView = NSHostingView(rootView: view)
  hostingView.frame = CGRect(origin: .zero, size: size)
  hostingView.setFrameSize(size)
  hostingView.layoutSubtreeIfNeeded()
  RunLoop.main.run(until: Date().addingTimeInterval(0.15))
  hostingView.layoutSubtreeIfNeeded()

  guard let bitmap = hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds) else {
    throw NSError(message: "Could not create bitmap for SwiftUI view")
  }
  bitmap.size = size
  hostingView.cacheDisplay(in: hostingView.bounds, to: bitmap)

  let image = NSImage(size: size)
  image.addRepresentation(bitmap)
  return image
}

func font(_ size: CGFloat, weight: NSFont.Weight) -> NSFont {
  let candidates = [
    "AppleSDGothicNeo-ExtraBold",
    "AppleSDGothicNeo-Bold",
    "AppleSDGothicNeo-SemiBold",
    "HelveticaNeue-Bold",
  ]

  for name in candidates {
    if let font = NSFont(name: name, size: size) {
      return NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
    }
  }

  return NSFont.systemFont(ofSize: size, weight: weight)
}

func paragraph(alignment: NSTextAlignment = .left, lineHeight: CGFloat? = nil) -> NSMutableParagraphStyle {
  let style = NSMutableParagraphStyle()
  style.alignment = alignment
  style.lineBreakMode = .byWordWrapping
  if let lineHeight {
    style.minimumLineHeight = lineHeight
    style.maximumLineHeight = lineHeight
  }
  return style
}

func drawText(_ text: String, in rect: CGRect, font: NSFont, color: NSColor, alignment: NSTextAlignment = .left, lineHeight: CGFloat? = nil) {
  let attrs: [NSAttributedString.Key: Any] = [
    .font: font,
    .foregroundColor: color,
    .paragraphStyle: paragraph(alignment: alignment, lineHeight: lineHeight),
  ]
  NSString(string: text).draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs)
}

func roundedRect(_ rect: CGRect, radius: CGFloat, color: NSColor) {
  color.setFill()
  NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
}

func rectFromTop(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, canvas: CGSize = canvasSize) -> CGRect {
  CGRect(x: x, y: canvas.height - y - height, width: width, height: height)
}

func drawCoverImage(_ image: NSImage, in rect: CGRect, fraction: CGFloat) {
  let sourceSize = image.size
  let scale = max(rect.width / sourceSize.width, rect.height / sourceSize.height)
  let sourceWidth = rect.width / scale
  let sourceHeight = rect.height / scale
  let sourceRect = CGRect(
    x: (sourceSize.width - sourceWidth) / 2,
    y: (sourceSize.height - sourceHeight) / 2,
    width: sourceWidth,
    height: sourceHeight
  )
  image.draw(in: rect, from: sourceRect, operation: .sourceOver, fraction: fraction)
}

func drawBackground(for shot: MacShot) {
  shot.background.setFill()
  CGRect(origin: .zero, size: canvasSize).fill()

  if let marketingBackground {
    drawCoverImage(marketingBackground, in: CGRect(origin: .zero, size: canvasSize), fraction: 0.34)
    shot.background.withAlphaComponent(0.54).setFill()
    CGRect(origin: .zero, size: canvasSize).fill()
  }

  NSGradient(colors: [
    NSColor.white.withAlphaComponent(0.12),
    NSColor.white.withAlphaComponent(0.00),
  ])?.draw(in: rectFromTop(0, 0, canvasSize.width, 680), angle: -90)

  shot.accent.withAlphaComponent(0.17).setFill()
  CGRect(x: 0, y: 0, width: canvasSize.width, height: 560).fill()
}

func drawChip(_ text: String, at point: CGPoint, accent: NSColor) -> CGFloat {
  let attrs: [NSAttributedString.Key: Any] = [
    .font: font(31, weight: .bold),
    .foregroundColor: NSColor.white,
  ]
  let textSize = NSString(string: text).size(withAttributes: attrs)
  let rect = CGRect(x: point.x, y: point.y, width: textSize.width + 48, height: 58)
  roundedRect(rect, radius: 29, color: accent.withAlphaComponent(0.26))
  NSColor.white.withAlphaComponent(0.16).setStroke()
  NSBezierPath(roundedRect: rect, xRadius: 29, yRadius: 29).stroke()
  NSString(string: text).draw(at: CGPoint(x: rect.minX + 24, y: rect.minY + 12), withAttributes: attrs)
  return rect.width
}

func drawChips(_ chips: [String], accent: NSColor) {
  var x: CGFloat = 1_700
  let y: CGFloat = canvasSize.height - 500
  for chip in chips {
    let width = drawChip(chip, at: CGPoint(x: x, y: y), accent: accent)
    x += width + 18
  }
}

func drawWindowChrome(content: NSImage, frame: CGRect, title: String, accent: NSColor) {
  let titlebarHeight: CGFloat = 72
  let radius: CGFloat = 32
  let shadow = NSShadow()
  shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
  shadow.shadowBlurRadius = 48
  shadow.shadowOffset = CGSize(width: 0, height: -18)
  shadow.set()
  roundedRect(frame, radius: radius, color: NSColor(calibratedWhite: 0.10, alpha: 1))
  NSShadow().set()

  let titlebar = CGRect(x: frame.minX, y: frame.maxY - titlebarHeight, width: frame.width, height: titlebarHeight)
  roundedRect(titlebar, radius: radius, color: NSColor(calibratedWhite: 0.13, alpha: 1))
  NSColor.white.withAlphaComponent(0.10).setStroke()
  NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius).stroke()

  let dotY = titlebar.midY - 10
  for (index, color) in [
    NSColor(calibratedRed: 1.00, green: 0.37, blue: 0.34, alpha: 1),
    NSColor(calibratedRed: 1.00, green: 0.78, blue: 0.22, alpha: 1),
    NSColor(calibratedRed: 0.23, green: 0.80, blue: 0.32, alpha: 1),
  ].enumerated() {
    roundedRect(CGRect(x: frame.minX + 34 + CGFloat(index) * 46, y: dotY, width: 20, height: 20), radius: 10, color: color)
  }

  drawText(
    title,
    in: CGRect(x: frame.minX, y: titlebar.minY + 21, width: frame.width, height: 34),
    font: font(24, weight: .bold),
    color: NSColor.white.withAlphaComponent(0.62),
    alignment: .center
  )

  let contentRect = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height - titlebarHeight)
  NSGraphicsContext.saveGraphicsState()
  NSBezierPath(roundedRect: contentRect, xRadius: 0, yRadius: 0).addClip()
  content.draw(in: contentRect, from: CGRect(origin: .zero, size: content.size), operation: .sourceOver, fraction: 1)
  NSGraphicsContext.restoreGraphicsState()

  accent.withAlphaComponent(0.22).setStroke()
  NSBezierPath(roundedRect: frame.insetBy(dx: 1, dy: 1), xRadius: radius, yRadius: radius).stroke()
}

func drawAppBadge(accent: NSColor) {
  let panel = CGRect(x: 150, y: 88, width: canvasSize.width - 300, height: 88)
  roundedRect(panel, radius: 28, color: NSColor.black.withAlphaComponent(0.24))
  roundedRect(CGRect(x: panel.minX + 26, y: panel.midY - 14, width: 28, height: 28), radius: 14, color: accent)
  drawText("ShuffleNote", in: CGRect(x: panel.minX + 72, y: panel.minY + 25, width: 420, height: 42), font: font(30, weight: .bold), color: NSColor.white)
  drawText("Mac용 아이디어 셔플 노트", in: CGRect(x: panel.maxX - 520, y: panel.minY + 27, width: 490, height: 38), font: font(25, weight: .semibold), color: NSColor.white.withAlphaComponent(0.78), alignment: .right)
}

func writePNG(_ image: NSImage, to url: URL) throws {
  try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
  guard let tiff = image.tiffRepresentation,
        let bitmap = NSBitmapImageRep(data: tiff),
        let data = bitmap.representation(using: .png, properties: [:]) else {
    throw NSError(message: "Could not encode PNG")
  }
  try data.write(to: url)
}

func normalizePixelSize(_ url: URL, to size: CGSize) throws {
  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/sips")
  process.arguments = ["-z", "\(Int(size.height))", "\(Int(size.width))", url.path]
  process.standardOutput = FileHandle.nullDevice
  process.standardError = FileHandle.nullDevice
  try process.run()
  process.waitUntilExit()
  if process.terminationStatus != 0 {
    throw NSError(message: "Could not resize \(url.path)")
  }
}

func clearGeneratedPNGs(in directory: URL) throws {
  guard FileManager.default.fileExists(atPath: directory.path) else { return }
  let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
  for file in files where file.pathExtension.lowercased() == "png" {
    try FileManager.default.removeItem(at: file)
  }
}

@MainActor
func generate() throws {
  try FileManager.default.createDirectory(at: rawRoot, withIntermediateDirectories: true)
  try FileManager.default.createDirectory(at: outputRoot, withIntermediateDirectories: true)
  try clearGeneratedPNGs(in: rawRoot)
  try clearGeneratedPNGs(in: outputRoot)

  for shot in macShots {
    let raw = try renderRawContent(for: shot)
    let rawURL = rawRoot.appendingPathComponent(shot.file)
    try writePNG(raw, to: rawURL)

    let image = NSImage(size: canvasSize)
    image.lockFocus()
    NSGraphicsContext.current?.imageInterpolation = .high

    drawBackground(for: shot)
    drawAppBadge(accent: shot.accent)
    drawText(shot.eyebrow, in: rectFromTop(150, 220, 900, 54), font: font(36, weight: .bold), color: shot.accent)
    drawText(shot.title, in: rectFromTop(150, 286, 1500, 210), font: font(72, weight: .heavy), color: NSColor.white, lineHeight: 88)
    drawText(shot.subtitle, in: rectFromTop(150, 502, 1500, 92), font: font(32, weight: .bold), color: NSColor.white.withAlphaComponent(0.86), lineHeight: 45)
    drawChips(shot.chips, accent: shot.accent)

    switch shot.contentKind {
    case .organizer:
      drawWindowChrome(content: raw, frame: CGRect(x: 150, y: 136, width: 2580, height: 1040), title: "ShuffleNote", accent: shot.accent)
    case .quickInput:
      drawWindowChrome(content: raw, frame: CGRect(x: 610, y: 210, width: 1660, height: 760), title: "빠른 입력", accent: shot.accent)
    case .settings:
      drawWindowChrome(content: raw, frame: CGRect(x: 840, y: 160, width: 1200, height: 880), title: "설정", accent: shot.accent)
    }

    image.unlockFocus()
    let outputURL = outputRoot.appendingPathComponent(shot.file)
    try writePNG(image, to: outputURL)
    try normalizePixelSize(outputURL, to: canvasSize)
  }

  print("Generated \(macShots.count) macOS App Store screenshots.")
}

@main
enum MacAppStoreScreenshotGenerator {
  @MainActor
  static func main() {
    do {
      try generate()
    } catch {
      fputs("\(error.localizedDescription)\n", stderr)
      exit(1)
    }
  }
}

private extension NSError {
  convenience init(message: String) {
    self.init(domain: "MacAppStoreScreenshots", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
  }
}
