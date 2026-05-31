import AppKit
import SwiftUI

struct CurrentLineTextEditor: NSViewRepresentable {
  @Binding var text: String
  var fontSize: CGFloat
  var contentInsets = NSSize(width: 18, height: 16)
  var focusTrigger: Int?
  var moveCursorToEndOnFocus = false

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
    textView.layoutManager?.delegate = textView
    textView.string = text
    textView.configureFont(size: fontSize)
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

    var needsDisplay = false
    if textView.string != text {
      let selectedLocation = min(textView.selectedRange().location, (text as NSString).length)
      textView.string = text
      textView.setSelectedRange(NSRange(location: selectedLocation, length: 0))
      textView.undoManager?.removeAllActions()
      needsDisplay = true
    }
    if textView.configureFont(size: fontSize) {
      needsDisplay = true
    }
    if textView.textContainerInset != contentInsets {
      textView.textContainerInset = contentInsets
      needsDisplay = true
    }
    if needsDisplay {
      textView.needsDisplay = true
    }

    if let focusTrigger, focusTrigger != context.coordinator.lastFocusTrigger {
      context.coordinator.lastFocusTrigger = focusTrigger
      let shouldMoveCursorToEnd = moveCursorToEndOnFocus
      DispatchQueue.main.async {
        Self.focus(textView, moveCursorToEnd: shouldMoveCursorToEnd)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak textView] in
          guard let textView else {
            return
          }
          Self.focus(textView, moveCursorToEnd: shouldMoveCursorToEnd)
        }
      }
    }

    scrollView.drawsBackground = false
  }

  private static func focus(_ textView: CurrentLineTextView, moveCursorToEnd: Bool) {
    if moveCursorToEnd {
      let endLocation = (textView.string as NSString).length
      textView.setSelectedRange(NSRange(location: endLocation, length: 0))
      textView.scrollRangeToVisible(NSRange(location: endLocation, length: 0))
    }
    textView.window?.makeKey()
    textView.window?.makeFirstResponder(textView)
    textView.needsDisplay = true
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

final class CurrentLineTextView: NSTextView, @preconcurrency NSLayoutManagerDelegate {
  private let currentLineColor = NSColor.controlAccentColor.withAlphaComponent(0.10)
  private var isApplyingFixedLineStyle = false
  private var configuredFontSize: CGFloat?
  private var fixedLineHeight: CGFloat = 24

  @discardableResult
  func configureFont(size: CGFloat) -> Bool {
    let fixedFont = NSFont.systemFont(ofSize: size)
    let nextLineHeight = max(24, ceil(fixedFont.ascender - fixedFont.descender + fixedFont.leading) + 6)
    guard configuredFontSize != size || font != fixedFont || fixedLineHeight != nextLineHeight else {
      return false
    }

    configuredFontSize = size
    font = fixedFont
    fixedLineHeight = nextLineHeight
    defaultParagraphStyle = fixedParagraphStyle()
    typingAttributes = [
      .font: fixedFont,
      .paragraphStyle: fixedParagraphStyle(),
      .foregroundColor: NSColor.textColor,
    ]
    if !hasMarkedText() {
      applyFixedLineStyle()
    }
    return true
  }

  func applyFixedLineStyle() {
    guard !isApplyingFixedLineStyle, let textStorage else {
      return
    }

    isApplyingFixedLineStyle = true
    defer {
      isApplyingFixedLineStyle = false
    }

    let selectedRange = selectedRange()
    let fullRange = NSRange(location: 0, length: (string as NSString).length)
    if fullRange.length > 0, let font {
      textStorage.addAttributes(
        [
          .font: font,
          .paragraphStyle: fixedParagraphStyle(),
        ],
        range: fullRange
      )
    }
    setSelectedRange(NSRange(
      location: min(selectedRange.location, fullRange.length),
      length: min(selectedRange.length, max(0, fullRange.length - min(selectedRange.location, fullRange.length)))
    ))
  }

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
      fillCurrentLine(centeredOn: NSRect(
        x: textContainerOrigin.x,
        y: textContainerOrigin.y,
        width: max(0, bounds.width - textContainerOrigin.x),
        height: currentLineHeight(layoutManager: layoutManager)
      ))
      return
    }

    let selectionLocation = min(selectedRange().location, textLength)
    if selectionLocation == textLength, string.hasSuffix("\n") {
      let extraLineRect = layoutManager.extraLineFragmentRect
      if !extraLineRect.isEmpty {
        fillCurrentLine(centeredOn: extraLineRect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y))
        return
      }
    }

    let characterIndex = min(selectionLocation, textLength - 1)
    let glyphIndex = layoutManager.glyphIndexForCharacter(at: characterIndex)
    let lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
    fillCurrentLine(centeredOn: lineRect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y))
  }

  private func fillCurrentLine(centeredOn lineRect: NSRect) {
    guard let layoutManager else {
      return
    }

    let lineHeight = currentLineHeight(layoutManager: layoutManager)
    var highlightRect = NSRect(
      x: 0,
      y: lineRect.midY - lineHeight / 2,
      width: bounds.width,
      height: lineHeight
    )
    highlightRect.origin.x = 0
    highlightRect.size.width = bounds.width

    currentLineColor.setFill()
    highlightRect.fill()
  }

  private func currentLineHeight(layoutManager: NSLayoutManager) -> CGFloat {
    fixedLineHeight
  }

  func layoutManager(
    _ layoutManager: NSLayoutManager,
    shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
    lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
    baselineOffset: UnsafeMutablePointer<CGFloat>,
    in textContainer: NSTextContainer,
    forGlyphRange glyphRange: NSRange
  ) -> Bool {
    lineFragmentRect.pointee.size.height = fixedLineHeight
    lineFragmentUsedRect.pointee.size.height = fixedLineHeight
    baselineOffset.pointee = centeredBaselineOffset()
    return true
  }

  private func centeredBaselineOffset() -> CGFloat {
    guard let font else {
      return fixedLineHeight * 0.68
    }

    let glyphHeight = font.ascender - font.descender
    let topInset = max(0, (fixedLineHeight - glyphHeight) / 2)
    return topInset + font.ascender
  }

  private func fixedParagraphStyle() -> NSParagraphStyle {
    let style = NSMutableParagraphStyle()
    style.minimumLineHeight = fixedLineHeight
    style.maximumLineHeight = fixedLineHeight
    style.lineSpacing = 0
    style.paragraphSpacing = 0
    style.paragraphSpacingBefore = 0
    return style
  }
}
