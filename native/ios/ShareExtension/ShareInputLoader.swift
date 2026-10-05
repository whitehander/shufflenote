import Foundation
import UniformTypeIdentifiers

enum ShareInputError: Error { case unsupported, failed }

struct LoadedShareInput {
  let content: String
  let sourceKind: String
}

enum ShareInputLoader {
  static func load(_ items: [NSExtensionItem], completion: @escaping (Result<LoadedShareInput, Error>) -> Void) {
    if let preprocessed = items.compactMap({ $0.userInfo?[NSExtensionJavaScriptPreprocessingResultsKey] as? [String: Any] })
      .compactMap({ info -> String? in
        if let string = info["url"] as? String { return string }
        if let url = info["url"] as? NSURL { return url.absoluteString }
        return nil
      }).first(where: isWebURL) {
      completion(.success(LoadedShareInput(content: preprocessed, sourceKind: "url")))
      return
    }

    let providers = items.flatMap { $0.attachments ?? [] }
    guard !providers.isEmpty else {
      let fallback = items.compactMap { $0.attributedContentText?.string }.filter { !$0.isEmpty }.joined(separator: "\n\n")
      completion(fallback.isEmpty ? .failure(ShareInputError.unsupported) : .success(LoadedShareInput(content: fallback, sourceKind: "text")))
      return
    }
    let group = DispatchGroup()
    let lock = NSLock()
    var results: [(Int, String, String)] = []
    var failures = 0
    providers.enumerated().forEach { index, provider in
      group.enter()
      let urlType = UTType.url.identifier
      let textType = UTType.plainText.identifier
      let type = provider.hasItemConformingToTypeIdentifier(urlType) ? urlType : (provider.hasItemConformingToTypeIdentifier(textType) ? textType : nil)
      guard let type else { group.leave(); return }
      func read(_ selectedType: String, _ mayFallback: Bool) {
        provider.loadItem(forTypeIdentifier: selectedType, options: nil) { item, error in
          if (error != nil || item == nil), mayFallback, provider.hasItemConformingToTypeIdentifier(textType) {
            read(textType, false)
            return
          }
          defer { group.leave() }
          guard error == nil, let value = item else { lock.lock(); failures += 1; lock.unlock(); return }
          let string: String
          let kind: String
          if let url = value as? URL, isWebURL(url.absoluteString) { string = url.absoluteString; kind = "url" }
          else if let url = value as? NSURL, isWebURL(url.absoluteString ?? "") { string = url.absoluteString ?? ""; kind = "url" }
          else if let text = value as? String { string = text; kind = "text" }
          else if let data = value as? Data, let text = String(data: data, encoding: .utf8) { string = text; kind = "text" }
          else { lock.lock(); failures += 1; lock.unlock(); return }
          lock.lock(); results.append((index, string, kind)); lock.unlock()
        }
      }
      read(type, type == urlType)
    }
    let completionLock = NSLock()
    var didComplete = false
    let finish: (Result<LoadedShareInput, Error>) -> Void = { result in
      completionLock.lock(); defer { completionLock.unlock() }
      guard !didComplete else { return }
      didComplete = true
      completion(result)
    }
    group.notify(queue: .global()) {
      lock.lock(); let ordered = results.sorted { $0.0 < $1.0 }; let failedCount = failures; lock.unlock()
      if ordered.isEmpty && failedCount == 0 {
        let fallback = items.compactMap { $0.attributedContentText?.string }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        finish(fallback.isEmpty ? .failure(ShareInputError.unsupported) : .success(LoadedShareInput(content: fallback, sourceKind: "text")))
        return
      }
      guard !ordered.isEmpty, failedCount == 0 else { finish(.failure(ShareInputError.failed)); return }
      let parts = ordered.map { ($0.1, $0.2) }
      finish(.success(LoadedShareInput(content: parts.map(\.0).joined(separator: "\n\n"), sourceKind: parts.contains(where: { $0.1 == "url" }) ? "url" : "text")))
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + 10) { finish(.failure(ShareInputError.failed)) }
  }

  private static func isWebURL(_ value: String) -> Bool {
    guard let components = URLComponents(string: value), let scheme = components.scheme?.lowercased() else { return false }
    return ["http", "https"].contains(scheme) && components.host != nil
  }
}
