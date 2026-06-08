import AppKit
import Carbon.HIToolbox
import SwiftUI

struct HotKeySettingsRow: View {
  let title: String
  @Binding var hotKey: GlobalHotKey

  var body: some View {
    HStack(spacing: 12) {
      Text(title)
        .font(.callout.weight(.semibold))
      Spacer()
      ShortcutRecorder(hotKey: $hotKey)
        .frame(width: 118, height: 28)
    }
  }
}

struct ShortcutRecorder: NSViewRepresentable {
  @Binding var hotKey: GlobalHotKey

  func makeNSView(context: Context) -> HotKeyRecorderButton {
    let button = HotKeyRecorderButton()
    button.hotKey = hotKey
    button.onChange = { hotKey in
      self.hotKey = hotKey
    }
    return button
  }

  func updateNSView(_ button: HotKeyRecorderButton, context: Context) {
    button.hotKey = hotKey
    button.onChange = { hotKey in
      self.hotKey = hotKey
    }
  }
}

final class HotKeyRecorderButton: NSButton {
  var hotKey = GlobalHotKey.defaultToggleQuickInput {
    didSet {
      updateTitle()
    }
  }

  var onChange: ((GlobalHotKey) -> Void)?
  private var isRecording = false

  override var acceptsFirstResponder: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    bezelStyle = .rounded
    setButtonType(.momentaryPushIn)
    font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
    target = self
    action = #selector(beginRecording)
    updateTitle()
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
  }

  @objc private func beginRecording() {
    isRecording = true
    window?.makeFirstResponder(self)
    updateTitle()
  }

  override func keyDown(with event: NSEvent) {
    if event.keyCode == UInt16(kVK_Escape) {
      isRecording = false
      updateTitle()
      return
    }

    guard let newHotKey = GlobalHotKey(event: event) else {
      title = "조합키 필요"
      NSSound.beep()
      return
    }

    hotKey = newHotKey
    isRecording = false
    onChange?(newHotKey)
    updateTitle()
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard isRecording else {
      return super.performKeyEquivalent(with: event)
    }

    keyDown(with: event)
    return true
  }

  private func updateTitle() {
    title = isRecording ? "입력 중..." : hotKey.displayString
  }
}

struct DelayInputRow: View {
  @ObservedObject var preferences: AppPreferences

  private var delayMinutes: Binding<Int> {
    Binding(
      get: {
        Int(preferences.quickReopenDelaySeconds) / 60
      },
      set: { newValue in
        updateDelay(minutes: newValue, seconds: delaySecondsValue)
      }
    )
  }

  private var delaySeconds: Binding<Int> {
    Binding(
      get: {
        delaySecondsValue
      },
      set: { newValue in
        updateDelay(minutes: delayMinutesValue, seconds: newValue)
      }
    )
  }

  private var delayMinutesValue: Int {
    Int(preferences.quickReopenDelaySeconds) / 60
  }

  private var delaySecondsValue: Int {
    Int(preferences.quickReopenDelaySeconds) % 60
  }

  var body: some View {
    HStack(spacing: 8) {
      Text("지연")
      DelayNumberField(value: delayMinutes, disabled: preferences.quickCloseMode != .delayed)
      Text("분")
      DelayNumberField(value: delaySeconds, disabled: preferences.quickCloseMode != .delayed)
      Text("초")
    }
  }

  private func updateDelay(minutes: Int, seconds: Int) {
    let clampedMinutes = min(max(minutes, 0), 999)
    let clampedSeconds = min(max(seconds, 0), 59)
    preferences.quickReopenDelaySeconds = Double(max(1, clampedMinutes * 60 + clampedSeconds))
  }
}

struct DelayNumberField: View {
  @Binding var value: Int
  let disabled: Bool

  var body: some View {
    TextField("", value: $value, format: .number)
      .textFieldStyle(.roundedBorder)
      .font(.callout.monospacedDigit())
      .multilineTextAlignment(.trailing)
      .frame(width: 54)
      .disabled(disabled)
  }
}
