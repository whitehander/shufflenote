import Foundation
import UniformTypeIdentifiers

@main
struct ShareInputRegression {
  private static let url = "https://example.com/read?q=1#part"
  private static var failures = 0

  static func main() {
    run("property-list URL wins over title") {
      let items = [makeItem(providers: [provider(type: UTType.propertyList.identifier, value: preprocessing(["url": url]) as NSSecureCoding), provider(type: UTType.plainText.identifier, value: "Example title" as NSString)])]
      expectSuccess(load(items), content: url, sourceKind: "url")
    }
    run("Safari preprocessing preserves page title with URL") {
      let title = "Example title"
      let items = [makeItem(providers: [provider(type: UTType.propertyList.identifier, value: preprocessing(["title": title, "url": url]) as NSSecureCoding)])]
      let result = load(items)
      expectSuccess(result, content: url, sourceKind: "url", title: title)
      guard case .success(let input) = result else { return }
      let draft = ShareEditorDraft.make(from: input)
      expect(draft.text == "\(title)\n\(url)\n\n", "title URL draft")
      expect(draft.selection == NSRange(location: draft.text.utf16.count, length: 0), "title URL cursor")
    }
    run("late URL wins over early title") {
      let items = [makeItem(providers: [provider(type: UTType.url.identifier, value: url as NSString, delay: 0.08), provider(type: UTType.plainText.identifier, value: "Example title" as NSString)])]
      expectSuccess(load(items), content: url, sourceKind: "url")
    }
    run("property-list Data and NSDictionary representations") {
      let dictionary = preprocessing(["url": url])
      let data = try! PropertyListSerialization.data(fromPropertyList: dictionary, format: .binary, options: 0)
      expectSuccess(load([makeItem(providers: [provider(type: UTType.propertyList.identifier, value: dictionary as NSSecureCoding)])]), content: url, sourceKind: "url")
      expectSuccess(load([makeItem(providers: [provider(type: UTType.propertyList.identifier, value: data as NSData)])]), content: url, sourceKind: "url")
    }
    run("typed URL String URL and UTF8 Data") {
      expectSuccess(load([makeItem(providers: [provider(type: UTType.url.identifier, value: url as NSString)])]), content: url, sourceKind: "url")
      expectSuccess(load([makeItem(providers: [provider(type: UTType.url.identifier, value: NSURL(string: url)!)])]), content: url, sourceKind: "url")
      expectSuccess(load([makeItem(providers: [provider(type: UTType.url.identifier, value: url.data(using: .utf8)! as NSData)])]), content: url, sourceKind: "url")
    }
    run("invalid preprocessing falls through to typed URL") {
      let invalid = preprocessing(["url": "Example title"])
      expectSuccess(load([makeItem(providers: [provider(type: UTType.propertyList.identifier, value: invalid as NSSecureCoding), provider(type: UTType.url.identifier, value: url as NSString)])]), content: url, sourceKind: "url")
    }
    run("failed typed URL recovers from URL plain-text representation") {
      let p = provider(representations: [(UTType.url.identifier, nil, NSError(domain: "test", code: 1)), (UTType.plainText.identifier, url as NSString, nil)])
      expectSuccess(load([makeItem(providers: [p])]), content: url, sourceKind: "url")
    }
    run("failed typed URL never stores site title") {
      let p = provider(representations: [(UTType.url.identifier, nil, NSError(domain: "test", code: 1)), (UTType.plainText.identifier, "Example title" as NSString, nil)])
      expectFailure(load([makeItem(providers: [p])]))
    }
    run("file URL never falls back to title") {
      let p = provider(representations: [(UTType.url.identifier, NSURL(fileURLWithPath: "/tmp/file"), nil), (UTType.plainText.identifier, "Example title" as NSString, nil)])
      expectFailure(load([makeItem(providers: [p])]))
    }
    run("text preserves Korean emoji and existing newlines") {
      let text = "첫 줄\n\n두 번째 📝"
      expectSuccess(load([makeItem(providers: [provider(type: UTType.plainText.identifier, value: text as NSString)])]), content: text, sourceKind: "text")
    }
    run("multiple URLs deduplicate in provider order") {
      let second = "https://example.com/second"
      let items = [makeItem(providers: [provider(type: UTType.url.identifier, value: url as NSString), provider(type: UTType.url.identifier, value: second as NSString), provider(type: UTType.url.identifier, value: url as NSString), provider(type: UTType.plainText.identifier, value: "Example title" as NSString)])]
      expectSuccess(load(items), content: "\(url)\n\n\(second)", sourceKind: "url")
    }
    run("multiple text providers preserve order") {
      let items = [makeItem(providers: [provider(type: UTType.plainText.identifier, value: "one" as NSString), provider(type: UTType.plainText.identifier, value: "two" as NSString)])]
      expectSuccess(load(items), content: "one\n\ntwo", sourceKind: "text")
    }
    run("attributed text fallback and unsupported input") {
      let attributed = makeItem(providers: [], attributed: "attributed 📝")
      expectSuccess(load([attributed]), content: "attributed 📝", sourceKind: "text")
      expectFailure(load([makeItem(providers: [provider(type: "public.image", value: NSData())])]))
    }
    run("timeout calls completion once") {
      let p = provider(type: UTType.url.identifier, value: url as NSString, delay: 0.2)
      var count = 0
      var result: Result<LoadedShareInput, Error>?
      ShareInputLoader.load([makeItem(providers: [p])], timeout: 0.05) { value in count += 1; result = value }
      waitForMainThread(0.35)
      guard count == 1, result != nil else { fail("completion count=\(count)") ; return }
      if case .success = result! { fail("timeout unexpectedly succeeded") }
    }
    run("URL draft starts memo after two LF") {
      let draft = ShareEditorDraft.make(from: LoadedShareInput(content: url, sourceKind: "url"))
      expect(draft.text == "\(url)\n\n", "draft text")
      expect(draft.selection == NSRange(location: draft.text.utf16.count, length: 0), "draft selection")
    }
    run("URL draft normalizes trailing CR and LF") {
      let draft = ShareEditorDraft.make(from: LoadedShareInput(content: "\(url)\r\n\n", sourceKind: "url"))
      expect(draft.text == "\(url)\n\n", "trailing newlines \(draft.text.debugDescription)")
    }
    run("text draft preserves emoji and selection uses UTF16") {
      let text = "메모 📝\n기존"
      let draft = ShareEditorDraft.make(from: LoadedShareInput(content: text, sourceKind: "text"))
      expect(draft.text == text, "text draft")
      expect(draft.selection.location == text.utf16.count, "UTF16 selection")
    }
    print(failures == 0 ? "PASS: ShareInputRegression" : "FAIL: \(failures) fixture(s)")
    exit(failures == 0 ? 0 : 1)
  }

  private static func run(_ name: String, _ body: () -> Void) {
    let before = failures; body(); print("\(failures == before ? "PASS" : "FAIL") \(name)")
  }

  private static func expectSuccess(_ result: Result<LoadedShareInput, Error>, content: String, sourceKind: String) {
    expectSuccess(result, content: content, sourceKind: sourceKind, title: nil)
  }

  private static func expectSuccess(_ result: Result<LoadedShareInput, Error>, content: String, sourceKind: String, title: String?) {
    guard case .success(let input) = result else { fail("expected success"); return }
    expect(input.content == content, "content=\(input.content)")
    expect(input.sourceKind == sourceKind, "sourceKind=\(input.sourceKind)")
    expect(input.title == title, "title=\(input.title ?? "nil")")
  }

  private static func expectFailure(_ result: Result<LoadedShareInput, Error>) {
    if case .success = result { fail("expected failure") }
  }

  private static func expect(_ condition: Bool, _ message: String) { if !condition { fail(message) } }
  private static func fail(_ message: String) { failures += 1; fputs("  \(message)\n", stderr) }

  private static func load(_ items: [NSExtensionItem]) -> Result<LoadedShareInput, Error> {
    var result: Result<LoadedShareInput, Error>?
    ShareInputLoader.load(items) { result = $0 }
    waitForMainThread(1)
    return result ?? .failure(ShareInputError.failed)
  }

  private static func waitForMainThread(_ seconds: TimeInterval) {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.005)) }
  }

  private static func provider(type: String, value: NSSecureCoding?, delay: TimeInterval = 0) -> NSItemProvider {
    provider(representations: [(type, value, nil)], delay: delay)
  }

  private static func provider(representations: [(String, NSSecureCoding?, Error?)], delay: TimeInterval = 0) -> NSItemProvider {
    let provider = NSItemProvider()
    for (type, value, error) in representations {
      provider.registerItem(forTypeIdentifier: type) { completion, _, _ in
        guard let completion else { return }
        let deliver = { completion(value, error) }
        if delay > 0 { DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: deliver) } else { deliver() }
      }
    }
    return provider
  }

  private static func makeItem(providers: [NSItemProvider], attributed: String? = nil) -> NSExtensionItem {
    let item = NSExtensionItem(); item.attachments = providers
    if let attributed { item.attributedContentText = NSAttributedString(string: attributed) }
    return item
  }

  private static func preprocessing(_ values: [String: String]) -> NSDictionary {
    NSDictionary(dictionary: [NSExtensionJavaScriptPreprocessingResultsKey: NSDictionary(dictionary: values)])
  }
}
