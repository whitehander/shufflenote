import AppKit
import Carbon.HIToolbox
import SwiftUI

struct MarkdownListTextChange: Equatable {
  let replacementRange: NSRange
  let replacementString: String
  let selectedRange: NSRange
}

enum MarkdownListEditingTransform {
  static func enter(in text: String, selectedRange: NSRange) -> MarkdownListTextChange? {
    let nsText = text as NSString
    let clampedSelection = clamp(selectedRange, textLength: nsText.length)
    let lineRange = lineRange(in: nsText, at: clampedSelection.location)
    let lineEnd = NSMaxRange(lineRange)
    let selectionEnd = NSMaxRange(clampedSelection)

    guard selectionEnd <= lineEnd else {
      return nil
    }

    let lineBeforeCursor = nsText.substring(with: NSRange(
      location: lineRange.location,
      length: clampedSelection.location - lineRange.location
    ))
    let lineAfterCursor = nsText.substring(with: NSRange(
      location: selectionEnd,
      length: lineEnd - selectionEnd
    ))

    if lineBeforeCursor == "- ", lineAfterCursor.isEmpty {
      return MarkdownListTextChange(
        replacementRange: lineRange,
        replacementString: "",
        selectedRange: NSRange(location: lineRange.location, length: 0)
      )
    }

    guard lineBeforeCursor.hasPrefix("- ") else {
      return nil
    }

    return MarkdownListTextChange(
      replacementRange: clampedSelection,
      replacementString: "\n- ",
      selectedRange: NSRange(location: clampedSelection.location + 3, length: 0)
    )
  }

  private static func clamp(_ range: NSRange, textLength: Int) -> NSRange {
    let location = min(max(0, range.location), textLength)
    let end = min(max(location, NSMaxRange(range)), textLength)
    return NSRange(location: location, length: end - location)
  }

  private static func lineRange(in text: NSString, at location: Int) -> NSRange {
    let clampedLocation = min(max(0, location), text.length)
    var start = 0
    var end = 0
    var contentsEnd = 0
    text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: clampedLocation, length: 0))
    return NSRange(location: start, length: contentsEnd - start)
  }
}

struct CurrentLineTextEditor: NSViewRepresentable {
  @Binding var text: String
  var fontSize: CGFloat
  var contentInsets = NSSize(width: 18, height: 16)
  var focusTrigger: Int?
  var moveCursorToEndOnFocus = false
  var onCommandEnter: (() -> Void)?
  var documentKey: String = "default"
  var actionController: EditorActionController?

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
    textView.onCommandEnter = onCommandEnter
    textView.onFind = { [weak actionController] in actionController?.execute(.find) }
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
    textView.isEditable = context.environment.isEnabled

    scrollView.documentView = textView
    context.coordinator.textView = textView
    context.coordinator.documentKey = documentKey
    if let actionController {
      actionController.attach(to: textView, documentKey: documentKey)
    }
    return scrollView
  }

  func updateNSView(_ scrollView: NSScrollView, context: Context) {
    context.coordinator.parent = self
    guard let textView = context.coordinator.textView else {
      return
    }

    textView.onCommandEnter = onCommandEnter
    textView.onFind = { [weak actionController] in actionController?.execute(.find) }
    textView.isEditable = context.environment.isEnabled
    if context.coordinator.documentKey != documentKey {
      context.coordinator.documentKey = documentKey
      textView.undoManager?.removeAllActions()
      actionController?.attach(to: textView, documentKey: documentKey)
    } else if let actionController {
      actionController.attach(to: textView, documentKey: documentKey)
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
      DispatchQueue.main.async { [textView] in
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
    var documentKey = ""

    init(_ parent: CurrentLineTextEditor) {
      self.parent = parent
    }

    func textDidChange(_ notification: Notification) {
      guard let textView = notification.object as? CurrentLineTextView else {
        return
      }
      parent.text = textView.string
      textView.invalidateCurrentLineHighlight()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
      guard let textView = notification.object as? CurrentLineTextView else {
        return
      }
      textView.invalidateCurrentLineHighlight()
    }
  }

  static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
    if let textView = coordinator.textView {
      coordinator.parent.actionController?.detach(from: textView)
    }
  }
}

final class CurrentLineTextView: NSTextView, @preconcurrency NSLayoutManagerDelegate {
  var onCommandEnter: (() -> Void)?
  var onFind: (() -> Void)?
  private let currentLineColor = NSColor.controlAccentColor.withAlphaComponent(0.10)
  private var isApplyingFixedLineStyle = false
  private var configuredFontSize: CGFloat?
  private var fixedLineHeight: CGFloat = 24
  private var lastCurrentLineRect: NSRect?

  func invalidateCurrentLineHighlight() {
    guard let layoutManager else { needsDisplay = true; return }
    let nextRect = currentLineHighlightRect(layoutManager: layoutManager)
    let dirtyRect = lastCurrentLineRect.map { $0.union(nextRect) } ?? nextRect
    lastCurrentLineRect = nextRect
    setNeedsDisplay(dirtyRect)
  }

  override func keyDown(with event: NSEvent) {
    guard !handleCommandEnter(event) else {
      return
    }
    super.keyDown(with: event)
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if handleCommandEnter(event) {
      return true
    }
    return super.performKeyEquivalent(with: event)
  }

  @objc func performFind(_ sender: Any?) {
    onFind?()
  }

  override func insertNewline(_ sender: Any?) {
    guard !hasMarkedText(),
          let change = MarkdownListEditingTransform.enter(in: string, selectedRange: selectedRange())
    else {
      super.insertNewline(sender)
      return
    }

    applyMarkdownListChange(change)
  }

  private func handleCommandEnter(_ event: NSEvent) -> Bool {
    guard event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command),
          event.keyCode == UInt16(kVK_Return) || event.keyCode == UInt16(kVK_ANSI_KeypadEnter),
          let onCommandEnter
    else {
      return false
    }

    onCommandEnter()
    return true
  }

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
      applyFixedLineStyle(applyToEntireDocument: true)
    }
    return true
  }

  private func applyMarkdownListChange(_ change: MarkdownListTextChange) {
    guard shouldChangeText(in: change.replacementRange, replacementString: change.replacementString) else {
      return
    }

    replaceCharacters(in: change.replacementRange, with: change.replacementString)
    setSelectedRange(change.selectedRange)
    didChangeText()
    if !hasMarkedText() {
      applyFixedLineStyle()
    }
    needsDisplay = true
  }

  func applyFixedLineStyle(applyToEntireDocument: Bool = false) {
    guard !isApplyingFixedLineStyle, let textStorage else {
      return
    }

    isApplyingFixedLineStyle = true
    defer {
      isApplyingFixedLineStyle = false
    }

    let selectedRange = selectedRange()
    let fullRange = NSRange(location: 0, length: textStorage.length)
    if fullRange.length > 0, let font {
      let characterIndex = min(selectedRange.location, fullRange.length - 1)
      let styleRange = applyToEntireDocument
        ? fullRange
        : (textStorage.string as NSString).paragraphRange(for: NSRange(location: characterIndex, length: 0))
      textStorage.addAttributes(
        [
          .font: font,
          .paragraphStyle: fixedParagraphStyle(),
        ],
        range: styleRange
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
    guard let layoutManager else {
      return
    }

    fillCurrentLine(centeredOn: currentLineHighlightRect(layoutManager: layoutManager))
  }

  private func currentLineHighlightRect(layoutManager: NSLayoutManager) -> NSRect {
    let textLength = textStorage?.length ?? 0
    guard textLength > 0 else {
      return NSRect(
        x: textContainerOrigin.x,
        y: textContainerOrigin.y,
        width: max(0, bounds.width - textContainerOrigin.x),
        height: currentLineHeight(layoutManager: layoutManager)
      )
    }

    let selectionLocation = min(selectedRange().location, textLength)
    let characterIndex = min(selectionLocation, textLength - 1)
    layoutManager.ensureLayout(forCharacterRange: NSRange(location: characterIndex, length: 1))
    var lineRect: NSRect
    if selectionLocation == textLength,
       textStorage?.string.utf16.last == unichar(10),
       !layoutManager.extraLineFragmentRect.isEmpty {
      lineRect = layoutManager.extraLineFragmentRect
    } else {
      let glyphIndex = layoutManager.glyphIndexForCharacter(at: characterIndex)
      lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
    }
    lineRect = lineRect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    let height = currentLineHeight(layoutManager: layoutManager)
    return NSRect(x: 0, y: lineRect.midY - height / 2, width: bounds.width, height: height)
  }

  private func fillCurrentLine(centeredOn lineRect: NSRect) {
    guard let layoutManager else {
      return
    }

    let lineHeight = currentLineHeight(layoutManager: layoutManager)
    let highlightRect = NSRect(x: 0, y: lineRect.midY - lineHeight / 2, width: bounds.width, height: lineHeight)
    lastCurrentLineRect = highlightRect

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
