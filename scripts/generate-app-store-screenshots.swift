import AppKit
import Foundation

struct Shot {
  let file: String
  let eyebrow: String
  let title: String
  let subtitle: String
  let chips: [String]
  let accent: NSColor
  let background: NSColor
}

struct TargetGroup {
  let directory: String
  let rawDirectory: String
  let size: CGSize
}

let shots: [Shot] = [
  Shot(
    file: "01-writing.png",
    eyebrow: "빠른 메모",
    title: "생각은 바로 쓰고\n판단은 나중에",
    subtitle: "떠오른 문장을 가볍게 남기고 자동 저장으로 흐름을 끊지 않습니다.",
    chips: ["자동 저장", "위치 메모", "집중 작성"],
    accent: NSColor(calibratedRed: 0.18, green: 0.43, blue: 0.92, alpha: 1),
    background: NSColor(calibratedRed: 0.04, green: 0.07, blue: 0.12, alpha: 1)
  ),
  Shot(
    file: "02-shuffle.png",
    eyebrow: "셔플 카드",
    title: "잊힌 노트를\n새 순서로 다시",
    subtitle: "좋아요, 스킵, 이전 동작으로 생각을 빠르게 분류합니다.",
    chips: ["랜덤 회고", "좋아요", "스킵"],
    accent: NSColor(calibratedRed: 0.93, green: 0.23, blue: 0.38, alpha: 1),
    background: NSColor(calibratedRed: 0.08, green: 0.05, blue: 0.08, alpha: 1)
  ),
  Shot(
    file: "03-ranking.png",
    eyebrow: "랭킹",
    title: "계속 볼 생각을\n위로 모으세요",
    subtitle: "반복해서 마음이 가는 노트가 자연스럽게 상단에 남습니다.",
    chips: ["좋아요순", "재발견", "아이디어 선별"],
    accent: NSColor(calibratedRed: 0.96, green: 0.65, blue: 0.19, alpha: 1),
    background: NSColor(calibratedRed: 0.10, green: 0.08, blue: 0.04, alpha: 1)
  ),
  Shot(
    file: "04-settings.png",
    eyebrow: "개인 설정",
    title: "쓰는 방식에 맞춰\n노트 환경 조정",
    subtitle: "언어, 날짜, 테마, 작성 배경과 내보내기를 한곳에서 관리합니다.",
    chips: ["테마", "언어", "Markdown 내보내기"],
    accent: NSColor(calibratedRed: 0.50, green: 0.39, blue: 0.96, alpha: 1),
    background: NSColor(calibratedRed: 0.06, green: 0.05, blue: 0.12, alpha: 1)
  ),
]

let repo = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let screenshotRoot = repo.appendingPathComponent("docs/app-store/assets/screenshots")
let marketingBackground = NSImage(contentsOf: repo.appendingPathComponent("docs/app-store/assets/source/marketing-background.png"))
let exactIPhone17ProFrameRenderer = URL(fileURLWithPath: "/Users/whitehander/.agents/skills/app-store-screenshots/scripts/render-ios-device-frame.swift")
let targetGroups = [
  TargetGroup(directory: "iphone-6.9", rawDirectory: "raw/iphone-17-pro-max", size: CGSize(width: 1320, height: 2868)),
  TargetGroup(directory: "iphone-6.7", rawDirectory: "raw/iphone-14-pro-max", size: CGSize(width: 1290, height: 2796)),
  TargetGroup(directory: "ipad-12.9", rawDirectory: "raw/ipad-pro-13", size: CGSize(width: 2048, height: 2732)),
]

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

func rectFromTop(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, canvas: CGSize) -> CGRect {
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

func drawBackground(size: CGSize, shot: Shot) {
  shot.background.setFill()
  CGRect(origin: .zero, size: size).fill()

  if let marketingBackground {
    drawCoverImage(marketingBackground, in: CGRect(origin: .zero, size: size), fraction: 0.42)
    shot.background.withAlphaComponent(0.48).setFill()
    CGRect(origin: .zero, size: size).fill()
  }

  let scale = size.width / 1320
  NSGradient(colors: [
    NSColor.white.withAlphaComponent(0.10),
    NSColor.white.withAlphaComponent(0.00),
  ])?.draw(in: rectFromTop(0, 0, size.width, 720 * scale, canvas: size), angle: -90)

  shot.accent.withAlphaComponent(0.18).setFill()
  CGRect(x: 0, y: 0, width: size.width, height: 520 * scale).fill()

  let diagonal = NSBezierPath()
  diagonal.move(to: CGPoint(x: 0, y: size.height * 0.30))
  diagonal.line(to: CGPoint(x: size.width, y: size.height * 0.45))
  diagonal.line(to: CGPoint(x: size.width, y: size.height * 0.36))
  diagonal.line(to: CGPoint(x: 0, y: size.height * 0.22))
  diagonal.close()
  shot.accent.withAlphaComponent(0.12).setFill()
  diagonal.fill()
}

func drawChip(_ text: String, at point: CGPoint, accent: NSColor, scale: CGFloat) -> CGFloat {
  let attrs: [NSAttributedString.Key: Any] = [
    .font: font(30 * scale, weight: .bold),
    .foregroundColor: NSColor.white,
  ]
  let textSize = NSString(string: text).size(withAttributes: attrs)
  let rect = CGRect(x: point.x, y: point.y, width: textSize.width + 42 * scale, height: 56 * scale)
  roundedRect(rect, radius: 28 * scale, color: accent.withAlphaComponent(0.24))
  NSColor.white.withAlphaComponent(0.14).setStroke()
  NSBezierPath(roundedRect: rect, xRadius: 28 * scale, yRadius: 28 * scale).stroke()
  NSString(string: text).draw(at: CGPoint(x: rect.minX + 21 * scale, y: rect.minY + 12 * scale), withAttributes: attrs)
  return rect.width
}

func drawChips(_ chips: [String], canvas: CGSize, accent: NSColor) {
  let scale = canvas.width / 1320
  var x = 88 * scale
  let y = canvas.height - 642 * scale
  for chip in chips {
    let attrs: [NSAttributedString.Key: Any] = [.font: font(30 * scale, weight: .bold)]
    let width = NSString(string: chip).size(withAttributes: attrs).width + 42 * scale
    if x + width > canvas.width - 88 * scale { break }
    _ = drawChip(chip, at: CGPoint(x: x, y: y), accent: accent, scale: scale)
    x += width + 16 * scale
  }
}

func colorArgument(_ color: NSColor) -> String {
  let rgb = color.usingColorSpace(.deviceRGB) ?? color
  return String(format: "%.4f,%.4f,%.4f", rgb.redComponent, rgb.greenComponent, rgb.blueComponent)
}

func renderExactIPhone17ProFrame(sourceURL: URL, canvas: CGSize, accent: NSColor) throws -> NSImage {
  guard FileManager.default.fileExists(atPath: exactIPhone17ProFrameRenderer.path) else {
    throw NSError(
      domain: "screenshots",
      code: 5,
      userInfo: [NSLocalizedDescriptionKey: "Missing exact iPhone 17 Pro frame renderer at \(exactIPhone17ProFrameRenderer.path)"]
    )
  }

  let temporaryURL = FileManager.default.temporaryDirectory
    .appendingPathComponent("shufflenote-iphone17-pro-frame-\(UUID().uuidString).png")
  let scale = canvas.width / 1320
  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
  process.arguments = [
    exactIPhone17ProFrameRenderer.path,
    "--input", sourceURL.path,
    "--output", temporaryURL.path,
    "--canvas-size", "\(Int(canvas.width))x\(Int(canvas.height))",
    "--screen-width", String(format: "%.3f", canvas.width * 0.63),
    "--screen-top", String(format: "%.3f", 765 * scale),
    "--accent", colorArgument(accent),
  ]
  let pipe = Pipe()
  process.standardOutput = pipe
  process.standardError = pipe
  try process.run()
  process.waitUntilExit()

  if process.terminationStatus != 0 {
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    let output = String(data: data, encoding: .utf8) ?? "unknown renderer failure"
    throw NSError(domain: "screenshots", code: 6, userInfo: [NSLocalizedDescriptionKey: output])
  }

  guard let frame = NSImage(contentsOf: temporaryURL) else {
    throw NSError(domain: "screenshots", code: 7, userInfo: [NSLocalizedDescriptionKey: "Could not load rendered iPhone 17 Pro frame \(temporaryURL.path)"])
  }
  try? FileManager.default.removeItem(at: temporaryURL)
  return frame
}

func drawDeviceScreenshot(_ image: NSImage, sourceURL: URL, canvas: CGSize, accent: NSColor) throws {
  let scale = canvas.width / 1320
  let isTabletCanvas = canvas.width >= 1800

  if !isTabletCanvas {
    let frame = try renderExactIPhone17ProFrame(sourceURL: sourceURL, canvas: canvas, accent: accent)
    frame.draw(in: CGRect(origin: .zero, size: canvas), from: CGRect(origin: .zero, size: frame.size), operation: .sourceOver, fraction: 1)
    return
  }

  let screenshotWidth = canvas.width * (isTabletCanvas ? 0.48 : 0.64)
  let screenshotHeight = screenshotWidth * image.size.height / image.size.width
  let top = (isTabletCanvas ? 720 : 790) * scale
  let screenRect = CGRect(
    x: (canvas.width - screenshotWidth) / 2,
    y: canvas.height - top - screenshotHeight,
    width: screenshotWidth,
    height: screenshotHeight
  )
  let deviceRect = screenRect.insetBy(dx: -38 * scale, dy: -48 * scale)
  let bezelRect = screenRect.insetBy(dx: -18 * scale, dy: -22 * scale)
  let outerRadius = 118 * scale
  let screenRadius = 78 * scale

  let shadow = NSShadow()
  shadow.shadowColor = NSColor.black.withAlphaComponent(0.62)
  shadow.shadowBlurRadius = 64 * scale
  shadow.shadowOffset = CGSize(width: 0, height: -24 * scale)
  shadow.set()
  let outerPath = NSBezierPath(roundedRect: deviceRect, xRadius: outerRadius, yRadius: outerRadius)
  NSGradient(colors: [
    NSColor(calibratedWhite: 0.19, alpha: 1),
    NSColor(calibratedWhite: 0.03, alpha: 1),
    NSColor(calibratedWhite: 0.16, alpha: 1),
  ])?.draw(in: outerPath, angle: 90)
  NSShadow().set()

  accent.withAlphaComponent(0.24).setStroke()
  outerPath.lineWidth = 2.2 * scale
  outerPath.stroke()

  let bezelPath = NSBezierPath(roundedRect: bezelRect, xRadius: 96 * scale, yRadius: 96 * scale)
  NSColor.black.setFill()
  bezelPath.fill()

  let clipPath = NSBezierPath(roundedRect: screenRect, xRadius: screenRadius, yRadius: screenRadius)
  NSGraphicsContext.saveGraphicsState()
  clipPath.addClip()
  image.draw(in: screenRect, from: CGRect(origin: .zero, size: image.size), operation: .sourceOver, fraction: 1)
  NSGraphicsContext.restoreGraphicsState()

  let highlightRect = CGRect(
    x: screenRect.minX + screenRect.width * 0.08,
    y: screenRect.minY + screenRect.height * 0.58,
    width: screenRect.width * 0.22,
    height: screenRect.height * 0.32
  )
  NSGradient(colors: [
    NSColor.white.withAlphaComponent(0.12),
    NSColor.white.withAlphaComponent(0.00),
  ])?.draw(in: NSBezierPath(roundedRect: highlightRect, xRadius: 42 * scale, yRadius: 42 * scale), angle: -20)
}

func drawAppBadge(canvas: CGSize, accent: NSColor) {
  let scale = canvas.width / 1320
  let isTabletCanvas = canvas.width >= 1800
  let panel = CGRect(x: 88 * scale, y: (isTabletCanvas ? 42 : 104) * scale, width: canvas.width - 176 * scale, height: 126 * scale)
  roundedRect(panel, radius: 32 * scale, color: NSColor.black.withAlphaComponent(0.23))
  let dot = CGRect(x: panel.minX + 28 * scale, y: panel.midY - 16 * scale, width: 32 * scale, height: 32 * scale)
  roundedRect(dot, radius: 16 * scale, color: accent)
  drawText("ShuffleNote", in: CGRect(x: dot.maxX + 18 * scale, y: panel.minY + 34 * scale, width: 360 * scale, height: 52 * scale), font: font(34 * scale, weight: .bold), color: NSColor.white)
  drawText("아이디어 셔플 노트", in: CGRect(x: panel.maxX - 370 * scale, y: panel.minY + 39 * scale, width: 340 * scale, height: 44 * scale), font: font(27 * scale, weight: .semibold), color: NSColor.white.withAlphaComponent(0.78), alignment: .right)
}

func writePNG(_ image: NSImage, to url: URL) throws {
  try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
  guard let tiff = image.tiffRepresentation,
        let bitmap = NSBitmapImageRep(data: tiff),
        let data = bitmap.representation(using: .png, properties: [:]) else {
    throw NSError(domain: "screenshots", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not encode PNG"])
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
    throw NSError(domain: "screenshots", code: 3, userInfo: [NSLocalizedDescriptionKey: "Could not resize \(url.path)"])
  }
}

func clearGeneratedPNGs(in directory: URL) throws {
  guard FileManager.default.fileExists(atPath: directory.path) else { return }
  let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
  for file in files where file.pathExtension.lowercased() == "png" {
    try FileManager.default.removeItem(at: file)
  }
}

for group in targetGroups {
  let outputDir = screenshotRoot.appendingPathComponent(group.directory)
  let rawDir = screenshotRoot.appendingPathComponent(group.rawDirectory)
  try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
  try clearGeneratedPNGs(in: outputDir)

  for shot in shots {
    let sourceURL = rawDir.appendingPathComponent(shot.file)
    guard let source = NSImage(contentsOf: sourceURL) else {
      throw NSError(domain: "screenshots", code: 2, userInfo: [NSLocalizedDescriptionKey: "Missing source \(sourceURL.path)"])
    }

    let size = group.size
    let scale = size.width / 1320
    let image = NSImage(size: size)
    image.lockFocus()
    NSGraphicsContext.current?.imageInterpolation = .high

    drawBackground(size: size, shot: shot)
    let side = 88 * scale
    drawText(shot.eyebrow, in: rectFromTop(side, 90 * scale, size.width - side * 2, 58 * scale, canvas: size), font: font(38 * scale, weight: .bold), color: shot.accent)
    drawText(shot.title, in: rectFromTop(side, 156 * scale, size.width - side * 2, 256 * scale, canvas: size), font: font(84 * scale, weight: .heavy), color: NSColor.white, lineHeight: 102 * scale)
    drawText(shot.subtitle, in: rectFromTop(side, 450 * scale, size.width - side * 2, 118 * scale, canvas: size), font: font(36 * scale, weight: .bold), color: NSColor.white.withAlphaComponent(0.88), lineHeight: 52 * scale)
    drawChips(shot.chips, canvas: size, accent: shot.accent)
    try drawDeviceScreenshot(source, sourceURL: sourceURL, canvas: size, accent: shot.accent)
    drawAppBadge(canvas: size, accent: shot.accent)

    image.unlockFocus()
    let outputURL = outputDir.appendingPathComponent(shot.file)
    try writePNG(image, to: outputURL)
    try normalizePixelSize(outputURL, to: size)
  }
}

print("Generated \(targetGroups.count * shots.count) App Store screenshots.")
