import ExpoModulesCore
import Foundation
import ShuffleNoteSyncCore
import UIKit

private struct EditorSelectionAnchors {
  let start: ShuffleNoteSyncCursor
  let end: ShuffleNoteSyncCursor
}

private struct LocalEditorOperation {
  let insertedText: String
  let deletedText: String
  var insertionAnchor: ShuffleNoteSyncCursor?
  var replayAnchor: ShuffleNoteSyncCursor
}

private final class InMemoryEditorSession {
  private var local: ShuffleNoteSyncDocument
  private var remote: ShuffleNoteSyncDocument
  private var pendingRemoteMerge = false
  private var undoStack: [LocalEditorOperation] = []
  private var redoStack: [LocalEditorOperation] = []
  private var selectionAnchors: EditorSelectionAnchors?

  init(seedText: String) throws {
    let seed = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("p1a-seed"), text: seedText)
    let bytes = seed.save()
    local = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("p1a-local"), savedBytes: bytes)
    remote = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("p1a-remote"), savedBytes: bytes)
  }

  var text: String { get throws { try local.text } }
  var hasPendingRemoteMerge: Bool { pendingRemoteMerge }
  var canUndo: Bool { !undoStack.isEmpty }
  var canRedo: Bool { !redoStack.isEmpty }
#if P1A_COMPOSITION_DIAGNOSTICS
  var diagnosticRemoteText: String { (try? remote.text) ?? "<error>" }
#endif

  func updateSelection(utf16Start: Int, utf16End: Int) throws {
    let text = try local.text
    guard let start = scalarOffset(in: text, utf16Offset: utf16Start), let end = scalarOffset(in: text, utf16Offset: utf16End) else { return }
    selectionAnchors = EditorSelectionAnchors(start: try local.cursor(at: UInt64(start)), end: try local.cursor(at: UInt64(end)))
  }

  func commitLocalText(_ nextText: String, selection: NSRange) throws {
    let previousText = try local.text
    guard previousText != nextText, let change = textChange(from: previousText, to: nextText) else {
      try updateSelection(utf16Start: selection.location, utf16End: selection.location + selection.length)
      return
    }
    let replayAnchor = try local.cursor(at: UInt64(change.start))
    try local.splice(at: UInt64(change.start), delete: Int64(change.deleted.unicodeScalars.count), insert: change.inserted)
    let insertionAnchor = change.inserted.isEmpty ? nil : try local.cursor(at: UInt64(change.start))
    undoStack.append(LocalEditorOperation(insertedText: change.inserted, deletedText: change.deleted, insertionAnchor: insertionAnchor, replayAnchor: replayAnchor))
    redoStack.removeAll()
    try updateSelection(utf16Start: selection.location, utf16End: selection.location + selection.length)
  }

  func stageRemoteAppend(_ text: String) throws {
    guard !text.isEmpty else { return }
    try remote.insert(text, at: UInt64(try remote.text.unicodeScalars.count))
    pendingRemoteMerge = true
  }

  func mergePendingRemote() throws {
    guard pendingRemoteMerge else { return }
    try local.merge(remote)
    pendingRemoteMerge = false
  }

  func undoLocal() throws {
    guard var operation = undoStack.popLast() else { return }
    let position: UInt64
    if let insertionAnchor = operation.insertionAnchor {
      position = try local.position(of: insertionAnchor)
      try local.splice(at: position, delete: Int64(operation.insertedText.unicodeScalars.count), insert: operation.deletedText)
    } else {
      position = try local.position(of: operation.replayAnchor)
      try local.splice(at: position, delete: 0, insert: operation.deletedText)
    }
    operation.replayAnchor = try local.cursor(at: position)
    redoStack.append(operation)
  }

  func redoLocal() throws {
    guard var operation = redoStack.popLast() else { return }
    let position = try local.position(of: operation.replayAnchor)
    try local.splice(at: position, delete: Int64(operation.deletedText.unicodeScalars.count), insert: operation.insertedText)
    operation.insertionAnchor = operation.insertedText.isEmpty ? nil : try local.cursor(at: position)
    undoStack.append(operation)
  }

#if P1A_COMPOSITION_DIAGNOSTICS
  func diagnosticUndoRange() -> String {
    guard let operation = undoStack.last else { return "empty" }
    let position = (try? local.position(of: operation.insertionAnchor ?? operation.replayAnchor)) ?? UInt64.max
    return "position=\(position),inserted=\(operation.insertedText),deleted=\(operation.deletedText),local=\((try? local.text) ?? "<error>")"
  }

  func diagnosticRedoRange() -> String {
    guard let operation = redoStack.last else { return "empty" }
    let position = (try? local.position(of: operation.replayAnchor)) ?? UInt64.max
    return "position=\(position),inserted=\(operation.insertedText),deleted=\(operation.deletedText),local=\((try? local.text) ?? "<error>")"
  }
#endif

  func resolvedSelection() throws -> NSRange? {
    guard let anchors = selectionAnchors else { return nil }
    let text = try local.text
    let start = try local.position(of: anchors.start)
    let end = try local.position(of: anchors.end)
    guard let utf16Start = utf16Offset(in: text, scalarOffset: Int(start)), let utf16End = utf16Offset(in: text, scalarOffset: Int(end)) else { return nil }
    return NSRange(location: min(utf16Start, utf16End), length: abs(utf16End - utf16Start))
  }

  private func textChange(from previous: String, to next: String) -> (start: Int, deleted: String, inserted: String)? {
    let previousScalars = Array(previous.unicodeScalars)
    let nextScalars = Array(next.unicodeScalars)
    var prefix = 0
    while prefix < previousScalars.count && prefix < nextScalars.count && previousScalars[prefix] == nextScalars[prefix] { prefix += 1 }
    var suffix = 0
    while suffix < previousScalars.count - prefix && suffix < nextScalars.count - prefix && previousScalars[previousScalars.count - 1 - suffix] == nextScalars[nextScalars.count - 1 - suffix] { suffix += 1 }
    let previousEnd = previousScalars.count - suffix
    let nextEnd = nextScalars.count - suffix
    return (start: prefix, deleted: String(String.UnicodeScalarView(previousScalars[prefix..<previousEnd])), inserted: String(String.UnicodeScalarView(nextScalars[prefix..<nextEnd])))
  }

  private func scalarOffset(in text: String, utf16Offset: Int) -> Int? {
    guard utf16Offset >= 0, let utf16Index = text.utf16.index(text.utf16.startIndex, offsetBy: utf16Offset, limitedBy: text.utf16.endIndex), let stringIndex = String.Index(utf16Index, within: text) else { return nil }
    return text[..<stringIndex].unicodeScalars.count
  }

  private func utf16Offset(in text: String, scalarOffset: Int) -> Int? {
    guard scalarOffset >= 0 && scalarOffset <= text.unicodeScalars.count else { return nil }
    let scalarIndex = text.unicodeScalars.index(text.unicodeScalars.startIndex, offsetBy: scalarOffset)
    guard let stringIndex = String.Index(scalarIndex, within: text) else { return nil }
    return text.utf16.distance(from: text.utf16.startIndex, to: stringIndex)
  }
}

public final class ShuffleNoteEditorSessionModule: Module {
  private weak var textView: UITextView?
  private var textObserver: NSObjectProtocol?
  private var session: InMemoryEditorSession?
  private var applyingRemoteText = false
  private var wasMarked = false
  private var eventHistory: [[String: Any]] = []
#if P1A_COMPOSITION_DIAGNOSTICS
  private var diagnosticTrace: [String] = []
#endif

  deinit { removeObservers() }

  public func definition() -> ModuleDefinition {
    Name("ShuffleNoteEditorSession")
    Events("onEditorState")
    AsyncFunction("attach") { [weak self] (viewTag: Int, seedText: String) -> [String: Any] in
      guard let self else { return ["attached": false] }
      guard let root = self.appContext?.findView(withTag: viewTag, ofType: UIView.self), let textView = Self.findTextView(in: root) else { return ["attached": false] }
      self.removeObservers()
      self.textView = textView
      self.session = try InMemoryEditorSession(seedText: seedText)
      try self.session?.updateSelection(utf16Start: textView.selectedRange.location, utf16End: textView.selectedRange.location + textView.selectedRange.length)
      self.installObserver(for: textView)
      self.emitState(reason: "attached")
      return ["attached": true, "text": try self.session?.text ?? ""]
    }.runOnQueue(.main)
    AsyncFunction("stageRemoteAppend") { [weak self] (text: String) -> [String: Any] in
      guard let self else { return ["attached": false] }
      return try self.stageRemoteAppend(text)
    }.runOnQueue(.main)
    AsyncFunction("undoLocal") { [weak self] () -> [String: Any] in
      guard let self, let session = self.session else { return ["attached": false] }
#if P1A_COMPOSITION_DIAGNOSTICS
      self.recordDiagnosticTrace("undo-range:\(session.diagnosticUndoRange())")
#endif
      self.traceDiagnosticState("undo-before")
      try session.undoLocal()
      self.traceDiagnosticState("undo-after-session")
      try self.renderSessionText(reason: "undo")
      self.traceDiagnosticState("undo-after-render")
      return self.statePayload()
    }.runOnQueue(.main)
    AsyncFunction("redoLocal") { [weak self] () -> [String: Any] in
      guard let self, let session = self.session else { return ["attached": false] }
#if P1A_COMPOSITION_DIAGNOSTICS
      self.recordDiagnosticTrace("redo-range:\(session.diagnosticRedoRange())")
#endif
      self.traceDiagnosticState("redo-before")
      try session.redoLocal()
      self.traceDiagnosticState("redo-after-session")
      try self.renderSessionText(reason: "redo")
      self.traceDiagnosticState("redo-after-render")
      return self.statePayload()
    }.runOnQueue(.main)
    AsyncFunction("snapshot") { [weak self] () -> [String: Any] in
      self?.reconcileNativeTextIfNeeded()
      return self?.statePayload() ?? ["attached": false]
    }
      .runOnQueue(.main)
    AsyncFunction("writeEvidence") { [weak self] () -> [String: Any] in
      guard let self else { return ["written": false] }
      let payload: [String: Any] = [
        "bundleId": Bundle.main.bundleIdentifier ?? "",
        "events": self.eventHistory,
        "finalState": self.statePayload()
      ]
      let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
      let url = try FileManager.default.url(
        for: .documentDirectory,
        in: .userDomainMask,
        appropriateFor: nil,
        create: true
      ).appendingPathComponent("p1a-editor-session-events.json")
      try data.write(to: url, options: .atomic)
      return ["written": true, "path": url.path, "eventCount": self.eventHistory.count]
    }.runOnQueue(.main)
#if P1A_COMPOSITION_DIAGNOSTICS
    // Simulator-only composition probe. This entry point is absent from
    // Release builds and exists solely to exercise the real attached
    // UITextView's marked-text lifecycle when XCTest cannot expose a live IME
    // range through software-keyboard taps.
    AsyncFunction("p1aInjectMarkedText") { [weak self] (text: String) -> [String: Any] in
      guard let self, let textView = self.textView else { return ["attached": false] }
      textView.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0))
      self.wasMarked = true
      return self.statePayload()
    }.runOnQueue(.main)
    AsyncFunction("p1aStageRemoteWhileMarked") { [weak self] (text: String) -> [String: Any] in
      guard let self, let textView = self.textView, self.session != nil else { return ["attached": false] }
      self.recordDiagnosticTrace("entered")
      // Keep the injection and remote staging in one main-thread transaction.
      // A UI button tap between these operations can commit the marked range
      // before the native module observes it.
      textView.selectedRange = NSRange(location: 0, length: 0)
      self.applyingRemoteText = true
      textView.setMarkedText("가", selectedRange: NSRange(location: 1, length: 0))
      self.applyingRemoteText = false
      self.wasMarked = true
      self.recordDiagnosticTrace("marked-set:isMarked=\(self.isMarkedTextActive)")
      self.emitState(reason: "test-hook-queued")
      // UIKit may publish the marked range only after setMarkedText returns to
      // the run loop. Stage the remote operation on the next main turn so the
      // guard observes the same marked transaction as the editor.
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(100)) { [weak self] in
        guard let self, self.textView != nil, self.session != nil else { return }
        self.recordDiagnosticTrace("callback-entered")
        let marked = self.isMarkedTextActive
        self.recordDiagnosticTrace("callback-marked:\(marked)")
        guard marked else {
          self.recordDiagnosticTrace("error:marked-inactive")
          self.sendEvent("onEditorState", ["reason": "test-hook-error", "error": "marked text was not active on deferred stage"])
          return
        }
        do {
          _ = try self.stageRemoteAppend(text)
          self.recordDiagnosticTrace("stage-complete:remoteDeferred=\(self.session?.hasPendingRemoteMerge ?? false)")
        } catch {
          self.recordDiagnosticTrace("error:\(String(describing: error))")
          var payload = self.statePayload()
          payload["reason"] = "test-hook-error"
          payload["error"] = String(describing: error)
          self.sendEvent("onEditorState", payload)
        }
      }
      var payload = self.statePayload()
      payload["reason"] = "test-hook-queued"
      payload["promiseResolved"] = true
      return payload
    }.runOnQueue(.main)
    AsyncFunction("p1aCommitMarkedText") { [weak self] () -> [String: Any] in
      guard let self, let textView = self.textView else { return ["attached": false] }
      self.traceDiagnosticState("p1a-commit-before-unmark")
      textView.unmarkText()
      self.traceDiagnosticState("p1a-commit-after-unmark")
      // The text-change notification synchronously lets handleNativeChange
      // commit the local insertion and merge the deferred remote append. The
      // UITextView can still expose its pre-merge projection at this point;
      // manually posting another notification here would run that handler a
      // second time and record a deletion for the remote suffix before the
      // deferred render runs.
      self.traceDiagnosticState("p1a-commit-return")
      let payload = self.statePayload()
      let pending = payload["remoteDeferred"] ?? "nil"
      let text = payload["text"] ?? "nil"
      let native = payload["nativeText"] ?? "nil"
      let marked = payload["marked"] ?? "nil"
      self.recordDiagnosticTrace("p1a-commit-return-state:pending=\(pending),text=\(text),native=\(native),marked=\(marked)")
      return payload
    }.runOnQueue(.main)
#endif
    OnDestroy { [weak self] in self?.removeObservers() }
  }

  private var isMarkedTextActive: Bool { textView?.markedTextRange != nil }

  private func installObserver(for textView: UITextView) {
    textObserver = NotificationCenter.default.addObserver(forName: UITextView.textDidChangeNotification, object: textView, queue: .main) { [weak self] _ in self?.handleNativeChange() }
  }

  private func removeObservers() {
    if let textObserver { NotificationCenter.default.removeObserver(textObserver) }
    textObserver = nil
  }

  private func handleNativeChange() {
    guard !applyingRemoteText, let textView, let session else { return }
    traceDiagnosticState("handle-entry")
    if isMarkedTextActive {
      wasMarked = true
      emitState(reason: "marked")
      traceDiagnosticState("handle-marked-return")
      return
    }
    do {
      traceDiagnosticState("handle-before-commit")
      try session.commitLocalText(textView.text ?? "", selection: textView.selectedRange)
      traceDiagnosticState("handle-after-commit")
      if wasMarked {
        wasMarked = false
        traceDiagnosticState("handle-before-merge")
        try session.mergePendingRemote()
        traceDiagnosticState("handle-after-merge")
        // UIKit is still completing the input transaction while this
        // notification is delivered. Defer the write until that transaction
        // has returned to the main run loop; otherwise setting `text` here can
        // terminate the app during Korean marked-text composition.
        DispatchQueue.main.async { [weak self] in
          guard let self else { return }
          do {
            try self.renderSessionText(reason: "marked-committed")
          } catch {
            self.sendEvent("onEditorState", ["reason": "error", "error": String(describing: error)])
          }
        }
      } else {
        emitState(reason: "local")
        traceDiagnosticState("handle-local-return")
      }
    } catch {
      sendEvent("onEditorState", ["reason": "error", "error": String(describing: error)])
    }
  }

  private func reconcileNativeTextIfNeeded() {
    guard !applyingRemoteText, let textView, let session else { return }
    traceDiagnosticState("reconcile-entry")
    guard let nativeText = textView.text, let sessionText = try? session.text, nativeText != sessionText else { return }
    if isMarkedTextActive {
      wasMarked = true
      emitState(reason: "marked")
      traceDiagnosticState("reconcile-marked-return")
      return
    }
    do {
      traceDiagnosticState("reconcile-before-commit")
      try session.commitLocalText(nativeText, selection: textView.selectedRange)
      traceDiagnosticState("reconcile-after-commit")
      if wasMarked {
        wasMarked = false
        traceDiagnosticState("reconcile-before-merge")
        try session.mergePendingRemote()
        traceDiagnosticState("reconcile-after-merge")
        DispatchQueue.main.async { [weak self] in
          guard let self else { return }
          do {
            try self.renderSessionText(reason: "marked-committed")
          } catch {
            self.sendEvent("onEditorState", ["reason": "error", "error": String(describing: error)])
          }
        }
      } else {
        emitState(reason: "local-reconciled")
        traceDiagnosticState("reconcile-local-return")
      }
    } catch {
      sendEvent("onEditorState", ["reason": "error", "error": String(describing: error)])
    }
  }

  private func stageRemoteAppend(_ text: String) throws -> [String: Any] {
    guard let session else { return ["attached": false] }
    traceDiagnosticState("stage-entry")
    reconcileNativeTextIfNeeded()
    traceDiagnosticState("stage-after-reconcile")
    try session.stageRemoteAppend(text)
    traceDiagnosticState("stage-after-remote-stage")
    if isMarkedTextActive {
      wasMarked = true
      emitState(reason: "remote-deferred")
      traceDiagnosticState("stage-deferred-return")
    } else {
      traceDiagnosticState("stage-before-merge")
      try session.mergePendingRemote()
      traceDiagnosticState("stage-after-merge")
      try renderSessionText(reason: "remote-applied")
    }
    return statePayload()
  }

  private func renderSessionText(reason: String) throws {
    guard let textView, let session else { return }
    applyingRemoteText = true
    // The native text view owns an in-flight undo transaction while keyboard
    // composition is active. Toggling its registration here can leave
    // `_UITextUndoManager` in an invalid state. Session undo/redo is tracked
    // by `InMemoryEditorSession`, so UIKit undo registration is not needed for
    // this projection update.
    textView.text = try session.text
    if let selection = try session.resolvedSelection() { textView.selectedRange = selection }
    applyingRemoteText = false
    emitState(reason: reason)
  }

  private func statePayload() -> [String: Any] {
    guard let session else { return ["attached": false] }
    let selection = textView?.selectedRange ?? NSRange(location: 0, length: 0)
    var payload: [String: Any] = ["attached": textView != nil, "text": (try? session.text) ?? "", "nativeText": textView?.text ?? "", "selectionStart": selection.location, "selectionEnd": selection.location + selection.length, "marked": isMarkedTextActive, "remoteDeferred": session.hasPendingRemoteMerge, "canUndoLocal": session.canUndo, "canRedoLocal": session.canRedo]
#if P1A_COMPOSITION_DIAGNOSTICS
    payload["diagnosticTrace"] = diagnosticTrace
#endif
    return payload
  }

#if P1A_COMPOSITION_DIAGNOSTICS
  private func recordDiagnosticTrace(_ entry: String) {
    diagnosticTrace.append(entry)
    if diagnosticTrace.count > 200 { diagnosticTrace.removeFirst(diagnosticTrace.count - 200) }
  }

  private func traceDiagnosticState(_ label: String) {
    guard let session else {
      recordDiagnosticTrace("\(label):session=nil")
      return
    }
    let local = (try? session.text) ?? "<error>"
    let native = textView?.text ?? "<nil>"
    recordDiagnosticTrace("\(label):marked=\(isMarkedTextActive),wasMarked=\(wasMarked),pending=\(session.hasPendingRemoteMerge),native=\(native),local=\(local),remote=\(session.diagnosticRemoteText)")
  }
#else
  private func recordDiagnosticTrace(_ entry: String) {}
  private func traceDiagnosticState(_ label: String) {}
#endif

  private func emitState(reason: String) {
    var payload = statePayload()
    payload["reason"] = reason
    payload["timestamp"] = ISO8601DateFormatter().string(from: Date())
    eventHistory.append(payload)
    if eventHistory.count > 200 { eventHistory.removeFirst(eventHistory.count - 200) }
    sendEvent("onEditorState", payload)
  }

  private static func findTextView(in root: UIView) -> UITextView? {
    if let textView = root as? UITextView { return textView }
    for subview in root.subviews {
      if let textView = findTextView(in: subview) { return textView }
    }
    return nil
  }
}
