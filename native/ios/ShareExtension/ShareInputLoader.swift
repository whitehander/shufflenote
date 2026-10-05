import Foundation
import UniformTypeIdentifiers

enum ShareInputError: Error { case unsupported, failed }

struct LoadedShareInput {
  let content: String
  let sourceKind: String
  let title: String?

  init(content: String, sourceKind: String, title: String? = nil) {
    self.content = content
    self.sourceKind = sourceKind
    self.title = title
  }
}

enum ShareInputLoader {
  static func load(_ items: [NSExtensionItem], timeout: TimeInterval = 10, completion: @escaping (Result<LoadedShareInput, Error>) -> Void) {
    ShareInputLoadOperation(items: items, timeout: timeout, completion: completion).start()
  }

  fileprivate static func isWebURL(_ value: String) -> Bool {
    guard let components = URLComponents(string: value), let scheme = components.scheme?.lowercased(),
          ["http", "https"].contains(scheme), let host = components.host, !host.isEmpty else { return false }
    return true
  }

  fileprivate static func stringValue(from value: Any) -> String? {
    if let url = value as? URL { return url.absoluteString }
    if let url = value as? NSURL { return url.absoluteString }
    if let string = value as? String { return string.trimmingCharacters(in: .whitespacesAndNewlines) }
    if let string = value as? NSString { return string.trimmingCharacters(in: .whitespacesAndNewlines) }
    if let data = value as? Data { return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) }
    if let data = value as? NSData { return String(data: data as Data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) }
    return nil
  }

  fileprivate static func dictionary(from value: Any) -> [String: Any]? {
    if let dictionary = value as? [String: Any] { return dictionary }
    if let dictionary = value as? NSDictionary {
      var result: [String: Any] = [:]
      for (key, value) in dictionary {
        if let key = key as? String { result[key] = value }
      }
      return result
    }
    if let data = value as? Data, let propertyList = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) {
      return dictionary(from: propertyList)
    }
    if let data = value as? NSData, let propertyList = try? PropertyListSerialization.propertyList(from: data as Data, options: [], format: nil) {
      return dictionary(from: propertyList)
    }
    return nil
  }
}

private final class ShareInputLoadOperation {
  private struct PreprocessedResult { let title: String?; let url: String?; let isWebPageSignal: Bool }
  private struct ProviderResult { let index: Int; let value: String?; let failed: Bool }

  private let items: [NSExtensionItem]
  private let providers: [NSItemProvider]
  private let timeout: TimeInterval
  private let completion: (Result<LoadedShareInput, Error>) -> Void
  private let stateQueue = DispatchQueue(label: "com.whitehander.shufflenote.share-input-loader")
  private var didFinish = false
  private var webPageSignal = false

  init(items: [NSExtensionItem], timeout: TimeInterval, completion: @escaping (Result<LoadedShareInput, Error>) -> Void) {
    self.items = items; self.providers = items.flatMap { $0.attachments ?? [] }; self.timeout = timeout; self.completion = completion
  }

  func start() {
    stateQueue.async { [self] in
      self.scheduleTimeout(); self.loadPreprocessingResults()
    }
  }

  private func scheduleTimeout() {
    stateQueue.asyncAfter(deadline: .now() + max(0, timeout)) { [self] in
      guard !self.didFinish else { return }; self.finish(.failure(ShareInputError.failed))
    }
  }

  private func finish(_ result: Result<LoadedShareInput, Error>) {
    guard !didFinish else { return }; didFinish = true
    DispatchQueue.main.async { [completion] in completion(result) }
  }

  private func loadPreprocessingResults() {
    let propertyListProviders = providers.enumerated().filter { $0.element.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier) }
    guard !propertyListProviders.isEmpty else { continueAfterPreprocessing(); return }
    var pending = propertyListProviders.count
    var results: [Int: PreprocessedResult] = [:]
    for (index, provider) in propertyListProviders {
      provider.loadItem(forTypeIdentifier: UTType.propertyList.identifier, options: nil) { [weak self] item, _ in
        guard let self else { return }
        self.stateQueue.async {
          guard !self.didFinish else { return }
          let result = Self.preprocessedResult(from: item); results[index] = result
          if result.isWebPageSignal { self.webPageSignal = true }
          pending -= 1; guard pending == 0 else { return }
          let ordered = propertyListProviders.compactMap { results[$0.offset] }
          if let result = ordered.first(where: { result in
            guard let url = result.url else { return false }
            return ShareInputLoader.isWebURL(url)
          }), let url = result.url {
            self.finish(.success(LoadedShareInput(content: url, sourceKind: "url", title: result.title)))
          } else { self.continueAfterPreprocessing() }
        }
      }
    }
  }

  private func continueAfterPreprocessing() {
    if let legacy = legacyPreprocessedResult() {
      finish(.success(LoadedShareInput(content: legacy.url, sourceKind: "url", title: legacy.title)))
      return
    }
    loadTypedURLs()
  }

  private func legacyPreprocessedResult() -> (url: String, title: String?)? {
    for item in items {
      guard let userInfo = item.userInfo, let value = userInfo[NSExtensionJavaScriptPreprocessingResultsKey],
            let dictionary = ShareInputLoader.dictionary(from: value), let rawURL = dictionary["url"],
            let url = ShareInputLoader.stringValue(from: rawURL), ShareInputLoader.isWebURL(url) else { continue }
      let title = dictionary["title"].flatMap { ShareInputLoader.stringValue(from: $0) }
      return (url, title)
    }
    return nil
  }

  private func loadTypedURLs() {
    let urlProviders = providers.enumerated().filter { $0.element.hasItemConformingToTypeIdentifier(UTType.url.identifier) }
    guard !urlProviders.isEmpty else { if webPageSignal { finish(.failure(ShareInputError.failed)) } else { loadPlainText() }; return }
    var pending = urlProviders.count
    var results: [Int: ProviderResult] = [:]
    for (index, provider) in urlProviders {
      loadURL(from: provider, index: index) { [weak self] result in
        guard let self else { return }
        self.stateQueue.async {
          guard !self.didFinish else { return }; results[index] = result; pending -= 1; guard pending == 0 else { return }
          let ordered = urlProviders.compactMap { results[$0.offset] }
          guard ordered.allSatisfy({ !$0.failed }), ordered.allSatisfy({ $0.value != nil }) else { self.finish(.failure(ShareInputError.failed)); return }
          var seen = Set<String>()
          let urls = ordered.compactMap { result -> String? in
            guard let value = result.value, seen.insert(value).inserted else { return nil }; return value
          }
          guard !urls.isEmpty else { self.finish(.failure(ShareInputError.failed)); return }
          self.finish(.success(LoadedShareInput(content: urls.joined(separator: "\n\n"), sourceKind: "url")))
        }
      }
    }
  }

  private func loadURL(from provider: NSItemProvider, index: Int, completion: @escaping (ProviderResult) -> Void) {
    provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, error in
      if error == nil, let item, let value = Self.webURL(from: item) { completion(ProviderResult(index: index, value: value, failed: false)); return }
      guard provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) else { completion(ProviderResult(index: index, value: nil, failed: true)); return }
      provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { text, textError in
        guard textError == nil, let text, let value = Self.webURL(from: text) else { completion(ProviderResult(index: index, value: nil, failed: true)); return }
        completion(ProviderResult(index: index, value: value, failed: false))
      }
    }
  }

  private func loadPlainText() {
    let textProviders = providers.enumerated().filter { $0.element.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) }
    guard !textProviders.isEmpty else {
      let fallback = items.compactMap { $0.attributedContentText?.string }.filter { !$0.isEmpty }.joined(separator: "\n\n")
      finish(fallback.isEmpty ? .failure(ShareInputError.unsupported) : .success(LoadedShareInput(content: fallback, sourceKind: "text"))); return
    }
    var pending = textProviders.count
    var results: [Int: ProviderResult] = [:]
    for (index, provider) in textProviders {
      provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { [weak self] item, error in
        guard let self else { return }
        self.stateQueue.async {
          guard !self.didFinish else { return }
          let result: ProviderResult
          if error == nil, let item, let value = Self.text(from: item) { result = ProviderResult(index: index, value: value, failed: false) }
          else { result = ProviderResult(index: index, value: nil, failed: true) }
          results[index] = result; pending -= 1; guard pending == 0 else { return }
          let ordered = textProviders.compactMap { results[$0.offset] }
          guard ordered.allSatisfy({ !$0.failed }) else { self.finish(.failure(ShareInputError.failed)); return }
          let content = ordered.compactMap(\.value).joined(separator: "\n\n")
          guard !content.isEmpty else { self.finish(.failure(ShareInputError.unsupported)); return }
          self.finish(.success(LoadedShareInput(content: content, sourceKind: "text")))
        }
      }
    }
  }

  private static func preprocessedResult(from item: NSSecureCoding?) -> PreprocessedResult {
    guard let item, let outer = ShareInputLoader.dictionary(from: item), let nestedValue = outer[NSExtensionJavaScriptPreprocessingResultsKey] else {
      return PreprocessedResult(title: nil, url: nil, isWebPageSignal: false)
    }
    guard let nested = ShareInputLoader.dictionary(from: nestedValue) else {
      return PreprocessedResult(title: nil, url: nil, isWebPageSignal: true)
    }
    let title = nested["title"].flatMap { ShareInputLoader.stringValue(from: $0) }
    let url = nested["url"].flatMap { ShareInputLoader.stringValue(from: $0) }
    return PreprocessedResult(title: title, url: url, isWebPageSignal: true)
  }

  private static func webURL(from item: Any) -> String? {
    guard let string = ShareInputLoader.stringValue(from: item), ShareInputLoader.isWebURL(string) else { return nil }; return string
  }

  private static func text(from item: Any) -> String? {
    if let string = item as? String { return string }
    if let string = item as? NSString { return string as String }
    if let data = item as? Data { return String(data: data, encoding: .utf8) }
    if let data = item as? NSData { return String(data: data as Data, encoding: .utf8) }
    return nil
  }
}
