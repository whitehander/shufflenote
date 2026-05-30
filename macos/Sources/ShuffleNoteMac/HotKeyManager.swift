import Carbon.HIToolbox
import Foundation

final class HotKeyManager: @unchecked Sendable {
  enum Action {
    case showMainWindow
    case toggleQuickInput

    var hotKeyID: UInt32 {
      switch self {
      case .showMainWindow:
        1
      case .toggleQuickInput:
        2
      }
    }
  }

  private var eventHandler: EventHandlerRef?
  private var hotKeys: [EventHotKeyRef?] = []
  private var actionsByID: [UInt32: Action] = [:]
  private let handler: @MainActor (Action) -> Void

  init(handler: @escaping @MainActor (Action) -> Void) {
    self.handler = handler
  }

  deinit {
    for hotKey in hotKeys {
      if let hotKey {
        UnregisterEventHotKey(hotKey)
      }
    }
    if let eventHandler {
      RemoveEventHandler(eventHandler)
    }
  }

  func start() {
    guard eventHandler == nil else {
      return
    }

    var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let selfPointer = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())

    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, userData in
        guard let event, let userData else {
          return noErr
        }

        var hotKeyID = EventHotKeyID()
        let status = GetEventParameter(
          event,
          EventParamName(kEventParamDirectObject),
          EventParamType(typeEventHotKeyID),
          nil,
          MemoryLayout<EventHotKeyID>.size,
          nil,
          &hotKeyID
        )
        guard status == noErr else {
          return status
        }

        let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
        Task { @MainActor in
          manager.handleHotKey(id: hotKeyID.id)
        }
        return noErr
      },
      1,
      &eventType,
      selfPointer,
      &eventHandler
    )
  }

  func registerHotKeys(_ definitions: [(action: Action, hotKey: GlobalHotKey)]) {
    unregisterHotKeys()
    actionsByID = [:]

    for definition in definitions {
      register(
        keyCode: definition.hotKey.keyCode,
        modifiers: definition.hotKey.modifiers,
        id: definition.action.hotKeyID
      )
    }
  }

  private func unregisterHotKeys() {
    for hotKey in hotKeys {
      if let hotKey {
        UnregisterEventHotKey(hotKey)
      }
    }
    hotKeys = []
  }

  private func register(keyCode: UInt32, modifiers: UInt32, id: UInt32) {
    var hotKeyRef: EventHotKeyRef?
    let hotKeyID = EventHotKeyID(signature: fourCharCode("SHFN"), id: id)
    let status = RegisterEventHotKey(
      keyCode,
      modifiers,
      hotKeyID,
      GetApplicationEventTarget(),
      0,
      &hotKeyRef
    )

    if status == noErr {
      hotKeys.append(hotKeyRef)
      switch id {
      case Action.showMainWindow.hotKeyID:
        actionsByID[id] = .showMainWindow
      case Action.toggleQuickInput.hotKeyID:
        actionsByID[id] = .toggleQuickInput
      default:
        break
      }
    } else {
      NSLog("Failed to register hot key \(id): \(status)")
    }
  }

  @MainActor
  private func handleHotKey(id: UInt32) {
    guard let action = actionsByID[id] else {
      return
    }
    handler(action)
  }
}

private func fourCharCode(_ string: String) -> OSType {
  string.utf8.reduce(0) { result, character in
    (result << 8) + OSType(character)
  }
}
