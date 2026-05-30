import AppKit
import SwiftUI

struct CurrentLineTextEditor: NSViewRepresentable {
  @Binding var text: String
  var fontSize: CGFloat
  var contentInsets = NSSize(width: 18, height: 16)
  var focusTrigger: Int?

  func makeCoordinator() -> Coordinator {
    Coordinator(self)
  }

  func makeNSView(context: Context) -> NSScrollView {
    let scrollView = NSScrollView()
    scrollView.drawsBackground = false
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.autohidesScrollers = true
    scrollView.borderType = .noBorder

    let textView = CurrentLineTextView()
    textView.delegate = context.coordinator
    textView.string = text
    textView.font = .systemFont(ofSize: fontSize)
    textView.isRichText = false
    textView.isAutomaticQuoteSubstitutionEnabled = false
    textView.isAutomaticDashSubstitutionEnabled = false
    textView.allowsUndo = true
    textView.drawsBackground = true
    textView.backgroundColor = .textBackgroundColor
    textView.textContainerInset = contentInsets
    textView.minSize = NSSize(width: 0, height: 0)
    textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    textView.isVerticallyResizable = true
    textView.isHorizontallyResizable = false
    textView.autoresizingMask = [.width]
    textView.textContainer?.widthTracksTextView = true
    textView.textContainer?.containerSize = NSSize(
      width: scrollView.contentSize.width,
      height: CGFloat.greatestFiniteMagnitude
    )

    scrollView.documentView = textView
    context.coordinator.textView = textView
    return scrollView
  }

  func updateNSView(_ scrollView: NSScrollView, context: Context) {
    context.coordinator.parent = self
    guard let textView = context.coordinator.textView else {
      return
    }

    if textView.string != text {
      let selectedLocation = min(textView.selectedRange().location, (text as NSString).length)
      textView.string = text
      textView.setSelectedRange(NSRange(location: selectedLocation, length: 0))
      textView.undoManager?.removeAllActions()
    }
    textView.font = .systemFont(ofSize: fontSize)
    textView.textContainerInset = contentInsets
    textView.needsDisplay = true

    if let focusTrigger, focusTrigger != context.coordinator.lastFocusTrigger {
      context.coordinator.lastFocusTrigger = focusTrigger
      DispatchQueue.main.async {
        textView.window?.makeFirstResponder(textView)
      }
    }

    scrollView.drawsBackground = false
  }

  final class Coordinator: NSObject, NSTextViewDelegate {
    var parent: CurrentLineTextEditor
    weak var textView: CurrentLineTextView?
    var lastFocusTrigger: Int?

    init(_ parent: CurrentLineTextEditor) {
      self.parent = parent
    }

    func textDidChange(_ notification: Notification) {
      guard let textView = notification.object as? CurrentLineTextView else {
        return
      }
      parent.text = textView.string
      textView.needsDisplay = true
    }

    func textViewDidChangeSelection(_ notification: Notification) {
      guard let textView = notification.object as? CurrentLineTextView else {
        return
      }
      textView.needsDisplay = true
    }
  }
}

final class CurrentLineTextView: NSTextView {
  private let currentLineColor = NSColor.controlAccentColor.withAlphaComponent(0.10)

  override func drawBackground(in rect: NSRect) {
    super.drawBackground(in: rect)
    drawCurrentLineHighlight()
  }

  private func drawCurrentLineHighlight() {
    guard let layoutManager, let textContainer else {
      return
    }

    layoutManager.ensureLayout(for: textContainer)

    let textLength = (string as NSString).length
    if textLength == 0 || layoutManager.numberOfGlyphs == 0 {
      fillCurrentLine(NSRect(
        x: 0,
        y: textContainerOrigin.y,
        width: bounds.width,
        height: (font?.boundingRectForFont.height ?? 15) + 6
      ))
      return
    }

    let selectionLocation = min(selectedRange().location, textLength)
    if selectionLocation == textLength, string.hasSuffix("\n") {
      let extraLineRect = layoutManager.extraLineFragmentRect
      if !extraLineRect.isEmpty {
        fillCurrentLine(extraLineRect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y))
        return
      }
    }

    let characterIndex = min(selectionLocation, textLength - 1)
    let glyphIndex = layoutManager.glyphIndexForCharacter(at: characterIndex)
    let lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
    fillCurrentLine(lineRect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y))
  }

  private func fillCurrentLine(_ lineRect: NSRect) {
    var highlightRect = lineRect
    highlightRect.origin.x = 0
    highlightRect.size.width = bounds.width
    highlightRect = highlightRect.insetBy(dx: 0, dy: -2)

    currentLineColor.setFill()
    highlightRect.fill()
  }
}
