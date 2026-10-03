import ExpoModulesCore
import UIKit

public final class ShuffleNoteWritingEditorView: ExpoView, UITextViewDelegate {
  public let onChangeText = EventDispatcher()
  public let onScore = EventDispatcher()
  public let onActionState = EventDispatcher()
  public let onEditingState = EventDispatcher()

  private let textView = FindableTextView()
  private let placeholderLabel = UILabel()
  private let searchContainer = UIStackView()
  private let searchField = UISearchTextField()
  private let searchCount = UILabel()
  private let previousButton = UIButton(type: .system)
  private let nextButton = UIButton(type: .system)
  private let closeSearchButton = UIButton(type: .system)
  private let fallbackScroll = UIScrollView()
  private let fallbackStack = UIStackView()
  private var actionOrder: [String] = []
  private var actionLabels: [String: String] = [:]
  private var actionButtons: [String: [UIButton]] = [:]
  private var currentText = ""
  private var lastPublishedText = ""
  private var documentKey = ""
  private var resetVersion = 0
  private var lastAppliedDocumentKey = ""
  private var lastAppliedResetVersion = -1
  private var pendingDocumentReset: [String: Any]?
  private var eventSequence = 0
  private var isApplyingExternalText = false
  private var scoreBusy = false
  private var canAdjustScore = false
  private var scoreRequestID = 0
  private var pendingScoreDocument: (key: String, version: Int)?
  private var searchRanges: [NSRange] = []
  private var searchIndex = 0
  private var keyboardObserver: NSObjectProtocol?
  private var didDismissActionsWithKeyboard = false

  required init(appContext: AppContext? = nil) {
    super.init(appContext: appContext)
    textView.onFind = { [weak self] in self?.findTapped() }
    textView.delegate = self
    textView.isEditable = true
    textView.isScrollEnabled = true
    textView.alwaysBounceVertical = true
    textView.backgroundColor = .clear
    textView.font = .preferredFont(forTextStyle: .body)
    textView.adjustsFontForContentSizeCategory = true
    textView.textContainerInset = UIEdgeInsets(top: 18, left: 18, bottom: 96, right: 18)
    addSubview(textView)
    placeholderLabel.textColor = .secondaryLabel
    placeholderLabel.font = .preferredFont(forTextStyle: .body)
    placeholderLabel.numberOfLines = 0
    placeholderLabel.isUserInteractionEnabled = false
    addSubview(placeholderLabel)

    searchContainer.axis = .horizontal
    searchContainer.alignment = .center
    searchContainer.spacing = 8
    searchContainer.isHidden = true
    searchField.addTarget(self, action: #selector(searchChanged), for: .editingChanged)
    searchCount.font = .preferredFont(forTextStyle: .caption1)
    previousButton.setTitle("‹", for: .normal)
    nextButton.setTitle("›", for: .normal)
    closeSearchButton.setTitle("×", for: .normal)
    previousButton.addTarget(self, action: #selector(previousResult), for: .touchUpInside)
    nextButton.addTarget(self, action: #selector(nextResult), for: .touchUpInside)
    closeSearchButton.addTarget(self, action: #selector(closeSearch), for: .touchUpInside)
    searchContainer.addArrangedSubview(searchField)
    searchContainer.addArrangedSubview(searchCount)
    searchContainer.addArrangedSubview(previousButton)
    searchContainer.addArrangedSubview(nextButton)
    searchContainer.addArrangedSubview(closeSearchButton)
    addSubview(searchContainer)

    fallbackScroll.showsHorizontalScrollIndicator = false
    fallbackScroll.alwaysBounceHorizontal = true
    fallbackStack.axis = .horizontal
    fallbackStack.spacing = 6
    fallbackStack.alignment = .center
    fallbackScroll.addSubview(fallbackStack)
    addSubview(fallbackScroll)
    fallbackScroll.isHidden = false

    keyboardObserver = NotificationCenter.default.addObserver(
      forName: UIResponder.keyboardWillChangeFrameNotification,
      object: nil,
      queue: .main
    ) { [weak self] note in self?.updateFallbackVisibility(note) }
    rebuildActions()
  }

  deinit {
    if let keyboardObserver { NotificationCenter.default.removeObserver(keyboardObserver) }
  }

  public override func layoutSubviews() {
    super.layoutSubviews()
    let searchHeight: CGFloat = searchContainer.isHidden ? 0 : 42
    let fallbackHeight: CGFloat = fallbackScroll.isHidden ? 0 : 58
    searchContainer.frame = CGRect(x: 12, y: 8, width: bounds.width - 24, height: searchHeight)
    textView.frame = CGRect(x: 0, y: searchHeight + 8, width: bounds.width, height: bounds.height - searchHeight - fallbackHeight)
    placeholderLabel.frame = CGRect(x: 18, y: searchHeight + 26, width: bounds.width - 36, height: 30)
    placeholderLabel.isHidden = !currentText.isEmpty
    fallbackScroll.frame = CGRect(x: 0, y: bounds.height - 48, width: bounds.width, height: 48)
    fallbackStack.frame = CGRect(x: 12, y: 0, width: max(fallbackStack.intrinsicContentSize.width, bounds.width - 24), height: 48)
  }

  public func setInitialText(_ value: String) {
    guard value != currentText || documentKey != lastAppliedDocumentKey || resetVersion != lastAppliedResetVersion else { return }
    isApplyingExternalText = true
    currentText = value
    lastPublishedText = value
    textView.text = value
    textView.undoManager?.removeAllActions()
    textView.selectedRange = NSRange(location: value.utf16.count, length: 0)
    isApplyingExternalText = false
    lastAppliedDocumentKey = documentKey
    lastAppliedResetVersion = resetVersion
    searchField.text = nil
    searchRanges = []
    searchIndex = 0
    searchContainer.isHidden = true
    recalculateSearch()
  }

  public func setDocumentReset(_ value: [String: Any]) {
    guard let key = value["documentKey"] as? String, let version = value["resetVersion"] as? Int, let text = value["text"] as? String else { return }
    if textView.markedTextRange != nil {
      if key != documentKey || version != resetVersion {
        pendingDocumentReset = value
      }
      return
    }
    pendingDocumentReset = nil
    let changed = key != documentKey || version != resetVersion || text != currentText
    documentKey = key
    resetVersion = version
    if changed {
      scoreBusy = false
      pendingScoreDocument = nil
      lastAppliedDocumentKey = ""
      setInitialText(text)
      rebuildActions()
      emitEditingState()
    }
  }

  public func setActionOrder(_ values: [String]) {
    actionOrder = values
    rebuildActions()
  }
  public func setActionLabels(_ values: [String: String]) { actionLabels = values; rebuildActions() }

  public func setTextColor(_ color: UIColor) { textView.textColor = color }
  public func setEditorBackgroundColor(_ color: UIColor) { backgroundColor = color; textView.backgroundColor = color }
  public func setPlaceholder(_ value: String) { placeholderLabel.text = value; textView.accessibilityLabel = value }
  public func setSelectionTint(_ color: UIColor) { textView.tintColor = color }
  public func setScoreBusy(_ value: Bool) {
    if value { scoreBusy = true }
    else if pendingScoreDocument == nil { scoreBusy = false }
    emitActionState()
  }
  public func setCanAdjustScore(_ value: Bool) { canAdjustScore = value; emitActionState() }
  public func setScoreRequestCompletion(_ value: [String: Any]?) {
    guard
      let value,
      let requestID = value["requestID"] as? Int,
      let key = value["documentKey"] as? String,
      let version = value["resetVersion"] as? Int,
      requestID == scoreRequestID,
      pendingScoreDocument?.key == key,
      pendingScoreDocument?.version == version,
      documentKey == key,
      resetVersion == version
    else { return }
    scoreBusy = false
    pendingScoreDocument = nil
    rebuildActions()
  }

  public func prepareForTransition(_ completion: @escaping ([String: Any]) -> Void) {
    let hadMarkedText = textView.markedTextRange != nil
    if hadMarkedText {
      textView.unmarkText()
    }
    textView.resignFirstResponder()
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.searchField.resignFirstResponder()
      if hadMarkedText { self.publishCurrentTextIfNeeded() }
      self.emitEditingState()
      completion(["text": self.textView.text ?? "", "selectionStart": self.textView.selectedRange.location, "selectionEnd": self.textView.selectedRange.upperBound, "documentReset": ["documentKey": self.documentKey, "resetVersion": self.resetVersion, "sequence": self.eventSequence]])
    }
  }

  public func focusEditor() { textView.becomeFirstResponder() }
  public func blurEditor() { textView.resignFirstResponder() }

  public func textViewDidChange(_ textView: UITextView) {
    guard !isApplyingExternalText else { return }
    currentText = textView.text ?? ""
    recalculateSearch()
    if textView.markedTextRange == nil { publishCurrentTextIfNeeded() }
    emitEditingState()
    emitActionState()
  }

  public func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
    guard text == "\n", range.length == 0 else { return true }
    let lineRange = (textView.text as NSString).lineRange(for: NSRange(location: range.location, length: 0))
    let lineStart = lineRange.location
    let line = (textView.text as NSString).substring(with: NSRange(location: lineStart, length: range.location - lineStart))
    if line == "- " {
      textView.textStorage.replaceCharacters(in: NSRange(location: lineStart, length: 2), with: "")
      textView.selectedRange = NSRange(location: lineStart, length: 0)
      return false
    }
    if line.hasPrefix("- ") {
      textView.textStorage.replaceCharacters(in: range, with: "\n- ")
      textView.selectedRange = NSRange(location: range.location + 3, length: 0)
      return false
    }
    return true
  }

  public func textViewDidChangeSelection(_ textView: UITextView) { emitEditingState(); emitActionState() }

  public func textViewDidBeginEditing(_ textView: UITextView) {
    didDismissActionsWithKeyboard = false
    updateFallbackVisibility()
  }

  private func rebuildActions() {
    actionButtons.removeAll()
    let accessory = makeActionStack()
    for id in actionOrder {
      let button = makeButton(label(for: id), action: actionSelector(for: id), accessibilityID: id)
      button.isEnabled = actionIsEnabled(id)
      actionButtons[id, default: []].append(button)
      accessory.addArrangedSubview(button)
    }
    let actionAccessory = makeActionAccessory(accessory)
    textView.inputAccessoryView = actionAccessory
    let searchAccessory = makeActionStack()
    for id in actionOrder {
      let button = makeButton(label(for: id), action: actionSelector(for: id), accessibilityID: id)
      actionButtons[id, default: []].append(button)
      searchAccessory.addArrangedSubview(button)
    }
    searchField.inputAccessoryView = makeActionAccessory(searchAccessory)
    if searchField.isFirstResponder { searchField.reloadInputViews() }
    else { textView.reloadInputViews() }
    fallbackStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
    for id in actionOrder {
      let button = makeButton(label(for: id), action: actionSelector(for: id), accessibilityID: id)
      button.isEnabled = actionIsEnabled(id)
      actionButtons[id, default: []].append(button)
      fallbackStack.addArrangedSubview(button)
    }
    setNeedsLayout()
  }

  private func makeActionAccessory(_ stack: UIStackView) -> EditorActionAccessoryView {
    let accessory = EditorActionAccessoryView()
    accessory.setContent(stack)
    accessory.setDismissButton(label: actionLabels["done"] ?? "Hide keyboard") { [weak self] in
      self?.dismissKeyboardAndActions()
    }
    return accessory
  }

  private func makeActionStack() -> UIStackView {
    let stack = UIStackView()
    stack.axis = .horizontal
    stack.alignment = .center
    stack.spacing = 6
    stack.isLayoutMarginsRelativeArrangement = true
    stack.layoutMargins = UIEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
    stack.backgroundColor = .secondarySystemBackground
    return stack
  }

  private func makeButton(_ title: String, action: Selector, accessibilityID: String? = nil) -> UIButton {
    let button = UIButton(type: .system)
    button.setTitle(title, for: .normal)
    button.titleLabel?.font = .preferredFont(forTextStyle: .subheadline)
    button.titleLabel?.adjustsFontForContentSizeCategory = true
    button.accessibilityLabel = accessibilityID.flatMap { actionLabels[$0] } ?? title
    button.contentEdgeInsets = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
    button.addTarget(self, action: action, for: .touchUpInside)
    button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    return button
  }

  private func label(for id: String) -> String {
    switch id { case "plusOne": return "+1"; case "minusOne": return "-1"; case "copy": return "Copy"; case "cut": return "Cut"; case "delete": return "Delete"; case "share": return "Share"; case "find": return "Find"; case "undo": return "Undo"; case "redo": return "Redo"; default: return id }
  }

  private func actionSelector(for id: String) -> Selector {
    switch id {
    case "copy": return #selector(copyTapped)
    case "cut": return #selector(cutTapped)
    case "delete": return #selector(deleteTapped)
    case "share": return #selector(shareTapped(_:))
    case "plusOne": return #selector(plusTapped)
    case "minusOne": return #selector(minusTapped)
    case "find": return #selector(findTapped)
    case "undo": return #selector(undoTapped)
    case "redo": return #selector(redoTapped)
    default: return #selector(doneTapped)
    }
  }

  private func actionIsEnabled(_ id: String) -> Bool {
    switch id {
    case "copy", "cut", "delete", "share": return !textView.text.isEmpty
    case "plusOne", "minusOne": return !scoreBusy && canAdjustScore
    case "undo": return textView.undoManager?.canUndo ?? false
    case "redo": return textView.undoManager?.canRedo ?? false
    default: return true
    }
  }

  @objc private func doneTapped() { dismissKeyboardAndActions() }

  private func dismissKeyboardAndActions() {
    performAfterComposition {
      self.didDismissActionsWithKeyboard = true
      self.textView.resignFirstResponder()
      self.searchField.resignFirstResponder()
      self.fallbackScroll.isHidden = true
    }
  }
  @objc private func copyTapped() { performAfterComposition { UIPasteboard.general.string = self.textView.text ?? ""; self.emitActionState() } }
  @objc private func cutTapped() { performAfterComposition { UIPasteboard.general.string = self.textView.text ?? ""; self.clearWholeBody(actionName: "Cut") } }
  @objc private func deleteTapped() { performAfterComposition { self.clearWholeBody(actionName: "Delete") } }
  @objc private func shareTapped(_ sender: UIButton) {
    performAfterComposition {
      guard let root = self.window?.rootViewController, !(self.textView.text ?? "").isEmpty else { return }
      let presenter = self.topPresenter(root)
      let controller = UIActivityViewController(activityItems: [self.textView.text ?? ""], applicationActivities: nil)
      if let popover = controller.popoverPresentationController {
        popover.sourceView = sender
        popover.sourceRect = sender.bounds
      }
      presenter.present(controller, animated: true)
    }
  }

  private func topPresenter(_ controller: UIViewController) -> UIViewController {
    if let presented = controller.presentedViewController { return topPresenter(presented) }
    if let nav = controller as? UINavigationController, let visible = nav.visibleViewController { return topPresenter(visible) }
    if let tab = controller as? UITabBarController, let selected = tab.selectedViewController { return topPresenter(selected) }
    return controller
  }
  @objc private func plusTapped() { performAfterComposition { self.score(delta: 1) } }
  @objc private func minusTapped() { performAfterComposition { self.score(delta: -1) } }
  private func score(delta: Int) {
    guard !scoreBusy && canAdjustScore else { return }
    scoreRequestID += 1
    scoreBusy = true
    pendingScoreDocument = (documentKey, resetVersion)
    onScore(["delta": delta, "requestID": scoreRequestID, "text": textView.text ?? "", "documentReset": ["documentKey": documentKey, "resetVersion": resetVersion, "sequence": eventSequence]])
    rebuildActions()
  }
  @objc private func findTapped() { performAfterComposition { self.searchContainer.isHidden = false; self.setNeedsLayout(); self.searchField.becomeFirstResponder() } }
  @objc private func undoTapped() { performAfterComposition { self.textView.undoManager?.undo(); self.emitActionState() } }
  @objc private func redoTapped() { performAfterComposition { self.textView.undoManager?.redo(); self.emitActionState() } }

  private func performAfterComposition(_ action: @escaping () -> Void) {
    let key = documentKey
    let version = resetVersion
    guard textView.markedTextRange != nil else { action(); return }
    textView.unmarkText()
    textView.resignFirstResponder()
    DispatchQueue.main.async { [weak self] in
      guard let self, self.documentKey == key, self.resetVersion == version else { return }
      self.publishCurrentTextIfNeeded()
      self.emitEditingState()
      if let pendingReset = self.pendingDocumentReset {
        self.pendingDocumentReset = nil
        self.setDocumentReset(pendingReset)
        guard self.documentKey == key, self.resetVersion == version else { return }
      }
      action()
    }
  }

  private func clearWholeBody(actionName: String) {
    guard !textView.text.isEmpty else { return }
    textView.undoManager?.beginUndoGrouping()
    textView.undoManager?.setActionName(actionName)
    replaceBodyForUndo(text: "", selection: NSRange(location: 0, length: 0), actionName: actionName)
    textView.undoManager?.endUndoGrouping()
    recalculateSearch()
    emitActionState()
  }

  private func replaceBodyForUndo(text: String, selection: NSRange, actionName: String) {
    let previousText = textView.text ?? ""
    let previousSelection = textView.selectedRange
    textView.undoManager?.registerUndo(withTarget: self) { target in
      target.replaceBodyForUndo(text: previousText, selection: previousSelection, actionName: actionName)
    }
    textView.undoManager?.setActionName(actionName)
    isApplyingExternalText = true
    textView.text = text
    currentText = text
    textView.selectedRange = selection
    isApplyingExternalText = false
    recalculateSearch()
    publishCurrentTextIfNeeded()
    emitActionState()
  }

  @objc private func searchChanged() { searchIndex = 0; recalculateSearch(); selectCurrentResult() }
  @objc private func previousResult() { guard !searchRanges.isEmpty else { return }; searchIndex = (searchIndex - 1 + searchRanges.count) % searchRanges.count; selectCurrentResult() }
  @objc private func nextResult() { guard !searchRanges.isEmpty else { return }; searchIndex = (searchIndex + 1) % searchRanges.count; selectCurrentResult() }
  @objc private func closeSearch() { searchField.text = nil; searchContainer.isHidden = true; searchRanges = []; searchIndex = 0; setNeedsLayout(); textView.becomeFirstResponder() }

  private func recalculateSearch() {
    let query = searchField.text ?? ""
    searchRanges = []
    guard !query.isEmpty else { searchCount.text = "0/0"; return }
    var searchRange = NSRange(location: 0, length: (textView.text as NSString).length)
    while searchRange.location < (textView.text as NSString).length {
      let found = (textView.text as NSString).range(of: query, options: [.caseInsensitive], range: searchRange)
      if found.location == NSNotFound { break }
      searchRanges.append(found)
      searchRange = NSRange(location: found.location + max(found.length, 1), length: (textView.text as NSString).length - found.location - max(found.length, 1))
    }
    searchIndex = min(searchIndex, max(searchRanges.count - 1, 0))
    searchCount.text = searchRanges.isEmpty ? "0/0" : "\(searchIndex + 1)/\(searchRanges.count)"
    previousButton.isEnabled = !searchRanges.isEmpty
    nextButton.isEnabled = !searchRanges.isEmpty
  }

  private func selectCurrentResult() {
    guard let range = searchRanges[safe: searchIndex] else { return }
    textView.selectedRange = range
    textView.scrollRangeToVisible(range)
    searchCount.text = "\(searchIndex + 1)/\(searchRanges.count)"
  }

  private func updateFallbackVisibility(_ note: Notification? = nil) {
    let keyboardFrame = (note?.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
    let keyboardVisible = keyboardFrame.map { frame in
      guard let window, frame.height > 0 else { return false }
      let frameInWindow = window.convert(frame, from: nil)
      return window.bounds.intersection(frameInWindow).height > 0
    } ?? false
    let editorHasFocus = textView.isFirstResponder || searchField.isFirstResponder
    fallbackScroll.isHidden = (keyboardVisible && editorHasFocus) || didDismissActionsWithKeyboard
    setNeedsLayout()
  }

  private func emitActionState() {
    onActionState(["canUndo": textView.undoManager?.canUndo ?? false, "canRedo": textView.undoManager?.canRedo ?? false])
    for (id, buttons) in actionButtons {
      for button in buttons { button.isEnabled = actionIsEnabled(id) }
    }
  }

  private func emitEditingState() {
    let marked = textView.markedTextRange != nil
    onEditingState(["documentReset": ["documentKey": documentKey, "resetVersion": resetVersion, "sequence": eventSequence], "marked": marked, "hasUncommittedInput": marked || (textView.text ?? "") != lastPublishedText])
  }

  private func publishCurrentTextIfNeeded() {
    currentText = textView.text ?? ""
    guard currentText != lastPublishedText else { return }
    lastPublishedText = currentText
    eventSequence += 1
    onChangeText(["text": currentText, "selectionStart": textView.selectedRange.location, "selectionEnd": textView.selectedRange.upperBound, "documentReset": ["documentKey": documentKey, "resetVersion": resetVersion, "sequence": eventSequence]])
  }
}

private final class EditorActionAccessoryView: UIView {
  private let scrollView = UIScrollView()
  private let dismissButton = UIButton(type: .system)
  private var stack: UIStackView?

  override var intrinsicContentSize: CGSize {
    CGSize(width: UIView.noIntrinsicMetric, height: 52)
  }

  override init(frame: CGRect) {
    super.init(frame: frame)
    scrollView.showsHorizontalScrollIndicator = false
    scrollView.alwaysBounceHorizontal = true
    addSubview(scrollView)
    dismissButton.setImage(UIImage(systemName: "chevron.down"), for: .normal)
    dismissButton.tintColor = .secondaryLabel
    dismissButton.contentHorizontalAlignment = .center
    dismissButton.contentVerticalAlignment = .center
    dismissButton.accessibilityTraits = .button
    addSubview(dismissButton)
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func setContent(_ stack: UIStackView) {
    self.stack?.removeFromSuperview()
    self.stack = stack
    scrollView.addSubview(stack)
    setNeedsLayout()
  }

  func setDismissButton(label: String, action: @escaping () -> Void) {
    dismissButton.accessibilityLabel = label
    dismissButton.removeTarget(nil, action: nil, for: .touchUpInside)
    dismissButton.addAction(UIAction { _ in action() }, for: .touchUpInside)
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let dismissWidth: CGFloat = 48
    scrollView.frame = CGRect(x: 0, y: 0, width: max(bounds.width - dismissWidth, 0), height: bounds.height)
    dismissButton.frame = CGRect(x: bounds.width - dismissWidth, y: 0, width: dismissWidth, height: bounds.height)
    guard let stack else { return }
    let width = max(stack.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width, scrollView.bounds.width)
    stack.frame = CGRect(x: 0, y: 0, width: width, height: bounds.height)
    scrollView.contentSize = CGSize(width: max(width, scrollView.bounds.width), height: bounds.height)
  }
}

private final class FindableTextView: UITextView {
  var onFind: (() -> Void)?

  override var keyCommands: [UIKeyCommand]? {
    [UIKeyCommand(title: "Find", action: #selector(findCommand), input: "f", modifierFlags: .command)]
  }

  @objc private func findCommand() { onFind?() }
}

private extension Array {
  subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
