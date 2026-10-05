import UIKit
import UniformTypeIdentifiers
import ShuffleNoteShareCore

final class ShareViewController: UIViewController, UITextViewDelegate {
  private let textView = UITextView()
  private let closeButton = UIButton(type: .system)
  private let openButton = UIButton(type: .system)
  private let saveButton = UIButton(type: .system)
  private let statusLabel = UILabel()
  private var requestId = UUID().uuidString.lowercased()
  private var sourceKind = "text"
  private var isSaving = false
  private var didFinishLoading = false
  private var didPersist = false
  private var didAppear = false
  private var requestCreatedAt: Int64?

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    configureUI()
    guard let items = extensionContext?.inputItems as? [NSExtensionItem], !items.isEmpty else { showError("No shared content was received."); return }
    ShareInputLoader.load(items) { [weak self] result in
      DispatchQueue.main.async {
        guard let self else { return }
        switch result {
        case .success(let input):
          let draft = ShareEditorDraft.make(from: input)
          self.textView.text = draft.text
          self.textView.selectedRange = draft.selection
          self.sourceKind = input.sourceKind
          self.didFinishLoading = true
          self.focusTextViewIfReady()
        case .failure: self.showError(NSLocalizedString("share_input_error", comment: ""))
        }
      }
    }
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    didAppear = true
    focusTextViewIfReady()
  }

  private func focusTextViewIfReady() {
    guard didAppear, didFinishLoading, textView.window != nil else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self, self.didAppear, self.didFinishLoading, self.textView.window != nil else { return }
      self.textView.becomeFirstResponder()
    }
  }

  private func configureUI() {
    closeButton.setTitle("×", for: .normal)
    closeButton.titleLabel?.font = .systemFont(ofSize: 32, weight: .regular)
    closeButton.accessibilityLabel = NSLocalizedString("share_cancel", comment: "")
    closeButton.addTarget(self, action: #selector(cancel), for: .touchUpInside)
    openButton.setTitle(NSLocalizedString("share_open", comment: ""), for: .normal)
    saveButton.setTitle(NSLocalizedString("share_save", comment: ""), for: .normal)
    openButton.accessibilityLabel = NSLocalizedString("share_open_accessibility", comment: "")
    saveButton.accessibilityLabel = NSLocalizedString("share_save_accessibility", comment: "")
    [openButton, saveButton].forEach { button in
      button.titleLabel?.font = .preferredFont(forTextStyle: .headline)
      button.titleLabel?.adjustsFontForContentSizeCategory = true
      button.contentEdgeInsets = UIEdgeInsets(top: 0, left: 18, bottom: 0, right: 18)
      button.backgroundColor = .secondarySystemBackground
      button.layer.cornerRadius = 22
      button.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
      button.widthAnchor.constraint(greaterThanOrEqualToConstant: 96).isActive = true
    }
    openButton.addTarget(self, action: #selector(openAndSave), for: .touchUpInside)
    saveButton.addTarget(self, action: #selector(saveAndClose), for: .touchUpInside)
    textView.font = .preferredFont(forTextStyle: .body)
    textView.adjustsFontForContentSizeCategory = true
    textView.textColor = .label
    textView.backgroundColor = .systemBackground
    textView.accessibilityLabel = NSLocalizedString("share_content", comment: "")
    statusLabel.font = .preferredFont(forTextStyle: .footnote)
    statusLabel.textColor = .secondaryLabel
    statusLabel.numberOfLines = 0
    let buttons = UIStackView(arrangedSubviews: [closeButton, UIView(), openButton, saveButton])
    buttons.axis = .horizontal; buttons.spacing = 10; buttons.alignment = .center
    let root = UIStackView(arrangedSubviews: [buttons, statusLabel, textView])
    root.axis = .vertical; root.spacing = 14; root.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(root)
    NSLayoutConstraint.activate([
      root.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 18),
      root.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -18),
      root.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 14),
      root.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -12),
      closeButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 48),
      closeButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
      textView.heightAnchor.constraint(greaterThanOrEqualToConstant: 120),
    ])
  }

  @objc private func cancel() { extensionContext?.cancelRequest(withError: NSError(domain: "ShuffleNoteShare", code: 1)) }
  @objc private func saveAndClose() { save(open: false) }
  @objc private func openAndSave() { save(open: true) }

  private func save(open: Bool) {
    guard !isSaving, didFinishLoading else { return }
    if didPersist {
      if open { openStoredRequest() }
      else { extensionContext?.completeRequest(returningItems: []) }
      return
    }
    let content = textView.text ?? ""
    guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { showError(NSLocalizedString("share_empty_error", comment: "")); return }
    guard content.lengthOfBytes(using: .utf8) <= 1_048_576 else { showError(NSLocalizedString("share_size_error", comment: "")); return }
    guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.whitehander.shufflenote") else { showError(NSLocalizedString("share_storage_error", comment: "")); return }
    setBusy(true)
    do {
      let repository = try ShareInboxRepository(databaseURL: group.appendingPathComponent("ShareInbox/share-inbox.sqlite"))
      let createdAt = requestCreatedAt ?? Int64(Date().timeIntervalSince1970 * 1000)
      requestCreatedAt = createdAt
      try repository.enqueue(requestId: requestId, content: content, createdAt: createdAt, sourceKind: sourceKind, openRequested: open)
      didPersist = true
      textView.isEditable = false
      guard open else { extensionContext?.completeRequest(returningItems: []); return }
      openStoredRequest()
    } catch { setBusy(false); showError(NSLocalizedString("share_storage_error", comment: "")) }
  }

  private func openStoredRequest() {
    setBusy(true)
    let url = URL(string: "shufflenote://shared-note/\(requestId)")!
    let lock = NSLock()
    var finished = false
    let finish: (Bool) -> Void = { [weak self] opened in
      lock.lock(); defer { lock.unlock() }
      guard !finished else { return }; finished = true
      DispatchQueue.main.async {
        guard let self else { return }
        if opened { self.extensionContext?.completeRequest(returningItems: []) }
        else { self.showSavedFallback() }
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { finish(false) }
    extensionContext?.open(url) { finish($0) }
  }

  private func setBusy(_ busy: Bool) { isSaving = busy; openButton.isEnabled = !busy; saveButton.isEnabled = !busy; closeButton.isEnabled = !busy; isModalInPresentation = busy }
  private func showError(_ text: String) { statusLabel.text = text; statusLabel.textColor = .systemRed }
  private func showSavedFallback() {
    statusLabel.text = NSLocalizedString("share_saved_fallback", comment: "")
    statusLabel.textColor = .secondaryLabel
    setBusy(false)
    openButton.isEnabled = true
    saveButton.setTitle(NSLocalizedString("share_close", comment: ""), for: .normal)
    saveButton.removeTarget(self, action: #selector(saveAndClose), for: .touchUpInside)
    saveButton.addTarget(self, action: #selector(closeSaved), for: .touchUpInside)
  }
  @objc private func closeSaved() { extensionContext?.completeRequest(returningItems: []) }
}
