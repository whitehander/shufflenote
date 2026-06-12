import AppKit
import CoreGraphics
import Foundation

struct Arguments {
  var owner = "ShuffleNoteMac"
  var output: String?
  var titleContains: String?
}

func parseArguments() throws -> Arguments {
  var arguments = Arguments()
  var iterator = CommandLine.arguments.dropFirst().makeIterator()

  while let argument = iterator.next() {
    switch argument {
    case "--owner":
      guard let value = iterator.next() else { throw NSError(message: "Missing --owner value") }
      arguments.owner = value
    case "--title":
      guard let value = iterator.next() else { throw NSError(message: "Missing --title value") }
      arguments.titleContains = value
    case "--output":
      guard let value = iterator.next() else { throw NSError(message: "Missing --output value") }
      arguments.output = value
    default:
      throw NSError(message: "Unknown argument \(argument)")
    }
  }

  guard arguments.output != nil else {
    throw NSError(message: "Missing --output path")
  }
  return arguments
}

func windowID(arguments: Arguments) throws -> CGWindowID {
  guard let infos = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
    throw NSError(message: "Unable to read on-screen windows")
  }

  let matches = infos.filter { info in
    let owner = info[kCGWindowOwnerName as String] as? String ?? ""
    let title = info[kCGWindowName as String] as? String ?? ""
    let layer = info[kCGWindowLayer as String] as? Int ?? 0
    let bounds = info[kCGWindowBounds as String] as? [String: CGFloat] ?? [:]
    let width = bounds["Width"] ?? 0
    let height = bounds["Height"] ?? 0

    guard layer == 0, owner.localizedCaseInsensitiveContains(arguments.owner), width > 100, height > 100 else {
      return false
    }

    if let titleContains = arguments.titleContains {
      return title.localizedCaseInsensitiveContains(titleContains)
    }
    return true
  }

  guard let match = matches.first,
        let id = match[kCGWindowNumber as String] as? UInt32
  else {
    let visibleOwners = infos.compactMap { $0[kCGWindowOwnerName as String] as? String }
      .uniqued()
      .sorted()
      .joined(separator: ", ")
    throw NSError(message: "No matching window for \(arguments.owner). Visible owners: \(visibleOwners)")
  }

  return CGWindowID(id)
}

func captureWindow(id: CGWindowID, to path: String) throws {
  let url = URL(fileURLWithPath: path)
  try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
  process.arguments = ["-x", "-o", "-l", "\(id)", path]
  try process.run()
  process.waitUntilExit()

  guard process.terminationStatus == 0, FileManager.default.fileExists(atPath: path) else {
    throw NSError(message: "Unable to capture window \(id)")
  }
}

do {
  let arguments = try parseArguments()
  let id = try windowID(arguments: arguments)
  try captureWindow(id: id, to: arguments.output!)
  print(arguments.output!)
} catch {
  fputs("\(error.localizedDescription)\n", stderr)
  exit(1)
}

private extension NSError {
  convenience init(message: String) {
    self.init(domain: "CaptureMacOSWindow", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
  }
}

private extension Array where Element: Hashable {
  func uniqued() -> [Element] {
    var seen = Set<Element>()
    return filter { seen.insert($0).inserted }
  }
}
