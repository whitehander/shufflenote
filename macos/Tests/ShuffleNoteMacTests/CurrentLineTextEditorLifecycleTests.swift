import AppKit
import SwiftUI
import XCTest
@testable import ShuffleNoteMac

@MainActor
final class CurrentLineTextEditorLifecycleTests: XCTestCase {
  func testDisabledEnvironmentGatesNativeEditingAndPreservesTextSelection() async throws {
    let gate = EditorLifecycleGate()
    let expectedText = "임시 lifecycle 입력"
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
      styleMask: [.titled],
      backing: .buffered,
      defer: false
    )
    window.contentView = NSHostingView(rootView: LifecycleGatedTextEditor(gate: gate, content: expectedText))
    window.makeKeyAndOrderFront(nil)
    defer { window.orderOut(nil) }

    let textView = try await waitForTextView(in: window.contentView)
    XCTAssertTrue(textView.isEditable)
    let selection = NSRange(location: 3, length: 4)
    textView.setSelectedRange(selection)

    gate.isBlocked = true
    await waitUntil { !textView.isEditable }
    XCTAssertEqual(textView.string, expectedText)
    XCTAssertEqual(textView.selectedRange(), selection)

    gate.isBlocked = false
    await waitUntil { textView.isEditable }
    XCTAssertEqual(textView.string, expectedText)
    XCTAssertEqual(textView.selectedRange(), selection)
  }

  private func waitForTextView(in view: NSView?) async throws -> CurrentLineTextView {
    for _ in 0..<300 {
      if let textView = findTextView(in: view) { return textView }
      try await Task.sleep(for: .milliseconds(10))
    }
    throw NSError(domain: "CurrentLineTextEditorLifecycleTests", code: 1)
  }

  private func waitUntil(
    timeout: TimeInterval = 3,
    condition: @MainActor () -> Bool
  ) async {
    let deadline = ProcessInfo.processInfo.systemUptime + timeout
    while !condition(), ProcessInfo.processInfo.systemUptime < deadline {
      try? await Task.sleep(for: .milliseconds(10))
    }
    XCTAssertTrue(condition(), "SwiftUI environment change did not reach NSTextView")
  }

  private func findTextView(in view: NSView?) -> CurrentLineTextView? {
    guard let view else { return nil }
    if let textView = view as? CurrentLineTextView { return textView }
    for subview in view.subviews {
      if let textView = findTextView(in: subview) { return textView }
    }
    return nil
  }
}

@MainActor
private final class EditorLifecycleGate: ObservableObject {
  @Published var isBlocked = false
}

@MainActor
private struct LifecycleGatedTextEditor: View {
  @ObservedObject var gate: EditorLifecycleGate
  @State private var content: String

  init(gate: EditorLifecycleGate, content: String) {
    self.gate = gate
    _content = State(initialValue: content)
  }

  var body: some View {
    CurrentLineTextEditor(
      text: $content,
      fontSize: 16,
      documentKey: "temporary-lifecycle-fixture"
    )
    .disabled(gate.isBlocked)
  }
}
