import AppKit
import Combine

@MainActor
final class EditorActionController: ObservableObject {
  @Published private(set) var canUndo = false
  @Published private(set) var canRedo = false
  @Published var canAdjustScore = false
  @Published var isFindPresented = false
  @Published var findQuery = "" { didSet { if oldValue != findQuery { updateFindResults() } } }
  @Published private(set) var findIndex = 0
  @Published private(set) var findRanges: [NSRange] = []

  weak var textView: CurrentLineTextView?
  weak var shareAnchor: NSView?
  var documentKey = ""
  var onScore: ((Int) -> Void)?
  var onBeforeActionClear: (() -> Void)?
  var onActionClearCancelled: (() -> Void)?
  private var picker: NSSharingServicePicker?
  private var observers: [NSObjectProtocol] = []
  private var selectionRestore: (documentKey: String, body: String, range: NSRange)?

  func attach(to textView: CurrentLineTextView, documentKey: String) {
    guard self.textView !== textView || self.documentKey != documentKey else { scheduleRefreshState(); return }
    self.textView = textView
    selectionRestore = nil
    self.documentKey = documentKey
    textView.undoManager?.removeAllActions()
    removeObservers()
    let center = NotificationCenter.default
    observers = [
      center.addObserver(forName: NSText.didChangeNotification, object: textView, queue: .main) { [weak self] _ in
        Task { @MainActor [weak self] in self?.refreshState() }
      },
      center.addObserver(forName: .NSUndoManagerDidUndoChange, object: textView.undoManager, queue: .main) { [weak self] _ in
        Task { @MainActor [weak self] in
          self?.restoreSelectionAfterUndoIfReady()
          self?.refreshState()
        }
      },
      center.addObserver(forName: .NSUndoManagerDidRedoChange, object: textView.undoManager, queue: .main) { [weak self] _ in
        Task { @MainActor [weak self] in self?.refreshState() }
      }
    ]
    DispatchQueue.main.async { [weak self, weak textView] in
      guard let self, let textView, self.textView === textView else { return }
      self.findQuery = ""
      self.isFindPresented = false
      self.refreshState()
    }
  }

  func detach(from textView: CurrentLineTextView) {
    guard self.textView === textView else { return }
    removeObservers()
    self.textView = nil
  }

  func execute(_ action: EditorActionID) {
    guard let textView else { return }
    switch action {
    case .copy:
      guard !textView.string.isEmpty else { return }
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(textView.string, forType: .string)
    case .cut:
      guard !textView.string.isEmpty else { return }
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(textView.string, forType: .string)
      clearBody(named: "Cut")
    case .delete:
      guard !textView.string.isEmpty else { return }
      clearBody(named: "Delete")
    case .share:
      guard !textView.string.isEmpty else { return }
      picker = NSSharingServicePicker(items: [textView.string])
      let anchor = shareAnchor ?? textView
      picker?.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    case .plusOne:
      onScore?(1)
    case .minusOne:
      onScore?(-1)
    case .find:
      isFindPresented = true
    case .undo:
      textView.undoManager?.undo()
      restoreSelectionAfterUndoIfReady()
      refreshState()
    case .redo:
      textView.undoManager?.redo()
      refreshState()
    }
  }

  func setShareAnchor(_ view: NSView) { shareAnchor = view }

  func closeFind() {
    isFindPresented = false
    findQuery = ""
    textView?.window?.makeFirstResponder(textView)
  }

  func moveFind(by offset: Int) {
    guard !findRanges.isEmpty, let textView else { return }
    findIndex = (findIndex + offset + findRanges.count) % findRanges.count
    textView.setSelectedRange(findRanges[findIndex])
    textView.scrollRangeToVisible(findRanges[findIndex])
  }

  private func clearBody(named name: String) {
    guard let textView, !textView.string.isEmpty else { return }
    onBeforeActionClear?()
    let oldText = textView.string
    let oldSelection = textView.selectedRange()
    textView.breakUndoCoalescing()
    let fullRange = NSRange(location: 0, length: (textView.string as NSString).length)
    guard textView.shouldChangeText(in: fullRange, replacementString: "") else {
      onActionClearCancelled?()
      return
    }
    let undoManager = textView.undoManager
    textView.replaceCharacters(in: fullRange, with: "")
    textView.didChangeText()
    textView.setSelectedRange(NSRange(location: 0, length: 0))
    selectionRestore = (documentKey, oldText, oldSelection)
    undoManager?.setActionName(name)
    refreshState()
  }

  private func updateFindResults() {
    guard let textView else { return }
    let text = textView.string as NSString
    guard !findQuery.isEmpty else {
      if !findRanges.isEmpty { findRanges = [] }
      if findIndex != 0 { findIndex = 0 }
      return
    }
    var ranges: [NSRange] = []
    var cursor = 0
    while cursor < text.length {
      let range = text.range(of: findQuery, options: [.caseInsensitive], range: NSRange(location: cursor, length: text.length - cursor))
      guard range.location != NSNotFound else { break }
      ranges.append(range)
      cursor = NSMaxRange(range)
    }
    if findRanges != ranges { findRanges = ranges }
    let nextIndex = min(findIndex, max(0, ranges.count - 1))
    if findIndex != nextIndex { findIndex = nextIndex }
    if let range = ranges[safe: findIndex] {
      textView.setSelectedRange(range)
      textView.scrollRangeToVisible(range)
    }
  }

  private func refreshState() {
    let nextCanUndo = textView?.undoManager?.canUndo ?? false
    let nextCanRedo = textView?.undoManager?.canRedo ?? false
    if canUndo != nextCanUndo { canUndo = nextCanUndo }
    if canRedo != nextCanRedo { canRedo = nextCanRedo }
    updateFindResults()
  }

  private func scheduleRefreshState() {
    DispatchQueue.main.async { [weak self] in self?.refreshState() }
  }

  private func restoreSelectionAfterUndoIfReady() {
    guard let selectionRestore,
          selectionRestore.documentKey == documentKey,
          let textView,
          textView.string == selectionRestore.body
    else { return }
    textView.setSelectedRange(selectionRestore.range)
    self.selectionRestore = nil
  }

  private func removeObservers() {
    let center = NotificationCenter.default
    observers.forEach(center.removeObserver)
    observers.removeAll()
  }
}

private extension Array {
  subscript(safe index: Index) -> Element? { indices.contains(index) ? self[index] : nil }
}
