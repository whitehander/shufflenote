import Carbon.HIToolbox
import Foundation

final class HotKeyManager: @unchecked Sendable {
  enum Action {
    case showMainWindow
    case toggleQuickInput
  }

  private var eventHandler: EventHandlerRef?
  private var hotKeys: [EventHotKeyRef?] = []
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

  func registerDefaults() {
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

    register(keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(cmdKey | optionKey), id: 1)
    register(keyCode: UInt32(kVK_ANSI_N), modifiers: UInt32(cmdKey | optionKey), id: 2)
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
    } else {
      NSLog("Failed to register hot key \(id): \(status)")
    }
  }

  @MainActor
  private func handleHotKey(id: UInt32) {
    switch id {
    case 1:
      handler(.showMainWindow)
    case 2:
      handler(.toggleQuickInput)
    default:
      break
    }
  }
}

private func fourCharCode(_ string: String) -> OSType {
  string.utf8.reduce(0) { result, character in
    (result << 8) + OSType(character)
  }
}
