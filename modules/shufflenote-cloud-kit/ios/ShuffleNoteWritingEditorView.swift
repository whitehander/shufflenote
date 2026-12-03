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
  private let fallbackDismissButton = UIButton(type: .system)
  private let fallbackGlass = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
  private let actionFeedbackLabel = UILabel()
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
    textView.textContainerInset = UIEdgeInsets(top: 18, left: 54, bottom: 96, right: 54)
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
    fallbackScroll.backgroundColor = .clear
    fallbackStack.axis = .horizontal
    fallbackStack.spacing = 8
    fallbackStack.alignment = .center
    fallbackScroll.addSubview(fallbackStack)
    fallbackGlass.isUserInteractionEnabled = false
    fallbackGlass.layer.cornerRadius = 18
    fallbackGlass.layer.cornerCurve = .continuous
    fallbackGlass.clipsToBounds = true
    fallbackGlass.layer.borderWidth = 1
    fallbackGlass.layer.borderColor = UIColor.white.withAlphaComponent(0.34).cgColor
    addSubview(fallbackGlass)
    fallbackDismissButton.setImage(UIImage(systemName: "chevron.down"), for: .normal)
    fallbackDismissButton.tintColor = .secondaryLabel
    fallbackDismissButton.backgroundColor = .clear
    fallbackDismissButton.accessibilityTraits = .button
    fallbackDismissButton.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)
    fallbackDismissButton.isHidden = true
    fallbackGlass.isHidden = true
    addSubview(fallbackDismissButton)
    addSubview(fallbackScroll)
    fallbackScroll.isHidden = true

    actionFeedbackLabel.font = .preferredFont(forTextStyle: .headline)
    actionFeedbackLabel.textColor = .label
    actionFeedbackLabel.textAlignment = .center
    actionFeedbackLabel.numberOfLines = 2
    actionFeedbackLabel.backgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.9)
    actionFeedbackLabel.layer.cornerRadius = 16
    actionFeedbackLabel.layer.cornerCurve = .continuous
    actionFeedbackLabel.layer.borderWidth = 1
    actionFeedbackLabel.layer.borderColor = UIColor.white.withAlphaComponent(0.45).cgColor
    actionFeedbackLabel.clipsToBounds = true
    actionFeedbackLabel.alpha = 0
    actionFeedbackLabel.isHidden = true
    actionFeedbackLabel.isUserInteractionEnabled = false
    addSubview(actionFeedbackLabel)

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
    searchContainer.frame = CGRect(x: 48, y: 8, width: bounds.width - 96, height: searchHeight)
    textView.frame = CGRect(x: 0, y: searchHeight + 8, width: bounds.width, height: bounds.height - searchHeight - fallbackHeight)
    placeholderLabel.frame = CGRect(x: 54, y: searchHeight + 26, width: bounds.width - 108, height: 30)
    placeholderLabel.isHidden = !currentText.isEmpty
    let dismissWidth: CGFloat = 44
    fallbackGlass.frame = CGRect(x: 0, y: bounds.height - 54, width: bounds.width, height: 52)
    fallbackScroll.frame = CGRect(x: 12, y: bounds.height - 50, width: max(bounds.width - 72, 0), height: 44)
    fallbackDismissButton.frame = CGRect(x: bounds.width - 56, y: bounds.height - 50, width: dismissWidth, height: 44)
    let stackWidth = max(fallbackStack.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width, fallbackScroll.bounds.width - 16)
    fallbackStack.frame = CGRect(x: 8, y: 0, width: stackWidth, height: 44)
    fallbackScroll.contentSize = CGSize(width: stackWidth + 16, height: 44)
    let feedbackWidth = min(max(bounds.width - 48, 220), 320)
    actionFeedbackLabel.frame = CGRect(x: (bounds.width - feedbackWidth) / 2, y: max((bounds.height - 64) / 2, 20), width: feedbackWidth, height: 64)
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
    guard values != actionOrder else { return }
    actionOrder = values
    rebuildActions()
  }
  public func setActionLabels(_ values: [String: String]) {
    guard values != actionLabels else { return }
    actionLabels = values
    rebuildActions()
  }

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
    let storage = textView.textStorage
    guard text == "\n", textView.markedTextRange == nil, range.length == 0, range.location <= storage.length else {
      return true
    }
    let source = storage.mutableString
    let lineStart = source.lineRange(for: range).location
    let prefixLength = range.location - lineStart
    guard prefixLength >= 2, source.substring(with: NSRange(location: lineStart, length: 2)) == "- " else {
      return true
    }
    if prefixLength == 2 {
      textView.textStorage.replaceCharacters(in: NSRange(location: lineStart, length: 2), with: "")
      textView.selectedRange = NSRange(location: lineStart, length: 0)
    } else {
      textView.textStorage.replaceCharacters(in: range, with: "\n- ")
      textView.selectedRange = NSRange(location: range.location + 3, length: 0)
    }
    textViewDidChange(textView)
    return false
  }

  public func textViewDidChangeSelection(_ textView: UITextView) { emitEditingState(); emitActionState() }

  public func textViewDidBeginEditing(_ textView: UITextView) {
    didDismissActionsWithKeyboard = false
    updateFallbackVisibility()
  }

  private func rebuildActions() {
    actionButtons.removeAll()
    fallbackStack.arrangedSubviews.forEach {
      fallbackStack.removeArrangedSubview($0)
      $0.removeFromSuperview()
    }
    for id in actionOrder {
      let button = makeButton(label(for: id), action: actionSelector(for: id), accessibilityID: id)
      button.isEnabled = actionIsEnabled(id)
      actionButtons[id, default: []].append(button)
      fallbackStack.addArrangedSubview(button)
    }
    fallbackDismissButton.accessibilityLabel = actionLabels["done"] ?? "Hide keyboard"
    fallbackDismissButton.accessibilityHint = "Dismiss the keyboard and editor actions"
    setNeedsLayout()
  }

  private func makeButton(_ title: String, action: Selector, accessibilityID: String? = nil) -> UIButton {
    let button = UIButton(type: .system)
    button.setTitle(title, for: .normal)
    button.setTitleColor(.systemBlue, for: .normal)
    button.setTitleColor(.secondaryLabel, for: .disabled)
    button.titleLabel?.font = .preferredFont(forTextStyle: .subheadline)
    button.titleLabel?.adjustsFontForContentSizeCategory = true
    button.backgroundColor = UIColor.white.withAlphaComponent(0.12)
    button.layer.cornerRadius = 12
    button.layer.cornerCurve = .continuous
    button.layer.borderWidth = 0.5
    button.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
    button.accessibilityLabel = accessibilityID.flatMap { actionLabels[$0] } ?? title
    button.contentEdgeInsets = UIEdgeInsets(top: 4, left: 9, bottom: 4, right: 9)
    button.addTarget(self, action: action, for: .touchUpInside)
    button.heightAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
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
    // Keep whole-body actions tappable on an empty draft so every tap can provide feedback.
    case "copy", "cut", "delete", "share": return true
    case "plusOne", "minusOne": return !scoreBusy && canAdjustScore
    case "undo": return textView.undoManager?.canUndo ?? false
    case "redo": return textView.undoManager?.canRedo ?? false
    default: return true
    }
  }

  @objc private func doneTapped() {
    NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(hideActionFeedback), object: nil)
    actionFeedbackLabel.isHidden = true
    actionFeedbackLabel.alpha = 0
    dismissKeyboardAndActions()
  }

  private func dismissKeyboardAndActions() {
    performAfterComposition {
      self.didDismissActionsWithKeyboard = true
      self.textView.resignFirstResponder()
      self.searchField.resignFirstResponder()
      self.fallbackScroll.isHidden = true
      self.fallbackDismissButton.isHidden = true
      self.fallbackGlass.isHidden = true
    }
  }
  @objc private func copyTapped() { performAfterComposition { UIPasteboard.general.string = self.textView.text ?? ""; self.emitActionState(); self.showActionFeedback(self.actionLabels["copyFeedback"] ?? "Copied!") } }
  @objc private func cutTapped() { performAfterComposition { UIPasteboard.general.string = self.textView.text ?? ""; self.clearWholeBody(actionName: "Cut"); self.showActionFeedback(self.actionLabels["cutFeedback"] ?? "Cut!") } }
  @objc private func deleteTapped() { performAfterComposition { self.clearWholeBody(actionName: "Delete"); self.showActionFeedback(self.actionLabels["deleteFeedback"] ?? "Deleted!") } }
  @objc private func shareTapped(_ sender: UIButton) {
    performAfterComposition {
      guard !(self.textView.text ?? "").isEmpty else {
        self.showActionFeedback(self.actionLabels["shareEmptyFeedback"] ?? "Nothing to share")
        return
      }
      guard let root = self.window?.rootViewController else { return }
      let presenter = self.topPresenter(root)
      let controller = UIActivityViewController(activityItems: [self.textView.text ?? ""], applicationActivities: nil)
      if let popover = controller.popoverPresentationController {
        popover.sourceView = sender
        popover.sourceRect = sender.bounds
      }
      presenter.present(controller, animated: true)
      self.showActionFeedback(self.actionLabels["shareFeedback"] ?? "Ready to share!")
    }
  }

  private func topPresenter(_ controller: UIViewController) -> UIViewController {
    if let presented = controller.presentedViewController { return topPresenter(presented) }
    if let nav = controller as? UINavigationController, let visible = nav.visibleViewController { return topPresenter(visible) }
    if let tab = controller as? UITabBarController, let selected = tab.selectedViewController { return topPresenter(selected) }
    return controller
  }
  @objc private func plusTapped() { performAfterComposition { guard !self.scoreBusy && self.canAdjustScore else { return }; self.score(delta: 1); self.showActionFeedback(self.actionLabels["plusOneFeedback"] ?? "+1") } }
  @objc private func minusTapped() { performAfterComposition { guard !self.scoreBusy && self.canAdjustScore else { return }; self.score(delta: -1); self.showActionFeedback(self.actionLabels["minusOneFeedback"] ?? "-1") } }
  private func score(delta: Int) {
    guard !scoreBusy && canAdjustScore else { return }
    scoreRequestID += 1
    scoreBusy = true
    pendingScoreDocument = (documentKey, resetVersion)
    onScore(["delta": delta, "requestID": scoreRequestID, "text": textView.text ?? "", "documentReset": ["documentKey": documentKey, "resetVersion": resetVersion, "sequence": eventSequence]])
    rebuildActions()
  }
  @objc private func findTapped() { performAfterComposition { self.searchContainer.isHidden = false; self.setNeedsLayout(); self.searchField.becomeFirstResponder(); self.showActionFeedback(self.actionLabels["findFeedback"] ?? "Find") } }
  @objc private func undoTapped() { performAfterComposition { guard self.textView.undoManager?.canUndo == true else { return }; self.textView.undoManager?.undo(); self.emitActionState(); self.showActionFeedback(self.actionLabels["undoFeedback"] ?? "Undone!") } }
  @objc private func redoTapped() { performAfterComposition { guard self.textView.undoManager?.canRedo == true else { return }; self.textView.undoManager?.redo(); self.emitActionState(); self.showActionFeedback(self.actionLabels["redoFeedback"] ?? "Redone!") } }

  private func showActionFeedback(_ message: String) {
    actionFeedbackLabel.text = "  \(message)  "
    actionFeedbackLabel.isHidden = false
    actionFeedbackLabel.alpha = 0
    setNeedsLayout()
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
    UIView.animate(withDuration: 0.16) { self.actionFeedbackLabel.alpha = 1 }
    NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(hideActionFeedback), object: nil)
    perform(#selector(hideActionFeedback), with: nil, afterDelay: 1.2)
  }

  @objc private func hideActionFeedback() {
    UIView.animate(withDuration: 0.22, animations: { self.actionFeedbackLabel.alpha = 0 }) { _ in
      self.actionFeedbackLabel.isHidden = true
    }
  }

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
    fallbackScroll.isHidden = !keyboardVisible || !editorHasFocus || didDismissActionsWithKeyboard
    fallbackDismissButton.isHidden = fallbackScroll.isHidden
    fallbackGlass.isHidden = fallbackScroll.isHidden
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
