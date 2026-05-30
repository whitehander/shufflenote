import AppKit
import Carbon.HIToolbox
import Foundation

struct GlobalHotKey: Equatable {
  var keyCode: UInt32
  var modifiers: UInt32

  static let defaultShowMainWindow = GlobalHotKey(
    keyCode: UInt32(kVK_ANSI_M),
    modifiers: UInt32(cmdKey | optionKey)
  )

  static let defaultToggleQuickInput = GlobalHotKey(
    keyCode: UInt32(kVK_ANSI_N),
    modifiers: UInt32(cmdKey | optionKey)
  )

  init(keyCode: UInt32, modifiers: UInt32) {
    self.keyCode = keyCode
    self.modifiers = modifiers
  }

  init?(event: NSEvent) {
    let mappedModifiers = GlobalHotKey.carbonModifiers(from: event.modifierFlags)
    let globalModifierMask = UInt32(cmdKey | optionKey | controlKey)
    guard mappedModifiers & globalModifierMask != 0 else {
      return nil
    }

    self.keyCode = UInt32(event.keyCode)
    self.modifiers = mappedModifiers
  }

  var displayString: String {
    "\(modifierDisplayString)\(keyDisplayString)"
  }

  private var modifierDisplayString: String {
    var symbols = ""
    if modifiers & UInt32(cmdKey) != 0 {
      symbols += "⌘"
    }
    if modifiers & UInt32(optionKey) != 0 {
      symbols += "⌥"
    }
    if modifiers & UInt32(controlKey) != 0 {
      symbols += "⌃"
    }
    if modifiers & UInt32(shiftKey) != 0 {
      symbols += "⇧"
    }
    return symbols
  }

  private var keyDisplayString: String {
    switch Int(keyCode) {
    case kVK_ANSI_A: "A"
    case kVK_ANSI_B: "B"
    case kVK_ANSI_C: "C"
    case kVK_ANSI_D: "D"
    case kVK_ANSI_E: "E"
    case kVK_ANSI_F: "F"
    case kVK_ANSI_G: "G"
    case kVK_ANSI_H: "H"
    case kVK_ANSI_I: "I"
    case kVK_ANSI_J: "J"
    case kVK_ANSI_K: "K"
    case kVK_ANSI_L: "L"
    case kVK_ANSI_M: "M"
    case kVK_ANSI_N: "N"
    case kVK_ANSI_O: "O"
    case kVK_ANSI_P: "P"
    case kVK_ANSI_Q: "Q"
    case kVK_ANSI_R: "R"
    case kVK_ANSI_S: "S"
    case kVK_ANSI_T: "T"
    case kVK_ANSI_U: "U"
    case kVK_ANSI_V: "V"
    case kVK_ANSI_W: "W"
    case kVK_ANSI_X: "X"
    case kVK_ANSI_Y: "Y"
    case kVK_ANSI_Z: "Z"
    case kVK_ANSI_0: "0"
    case kVK_ANSI_1: "1"
    case kVK_ANSI_2: "2"
    case kVK_ANSI_3: "3"
    case kVK_ANSI_4: "4"
    case kVK_ANSI_5: "5"
    case kVK_ANSI_6: "6"
    case kVK_ANSI_7: "7"
    case kVK_ANSI_8: "8"
    case kVK_ANSI_9: "9"
    case kVK_Space: "Space"
    case kVK_Return: "Return"
    case kVK_Tab: "Tab"
    case kVK_Escape: "Esc"
    case kVK_Delete: "Delete"
    case kVK_ForwardDelete: "Forward Delete"
    case kVK_LeftArrow: "←"
    case kVK_RightArrow: "→"
    case kVK_UpArrow: "↑"
    case kVK_DownArrow: "↓"
    case kVK_F1: "F1"
    case kVK_F2: "F2"
    case kVK_F3: "F3"
    case kVK_F4: "F4"
    case kVK_F5: "F5"
    case kVK_F6: "F6"
    case kVK_F7: "F7"
    case kVK_F8: "F8"
    case kVK_F9: "F9"
    case kVK_F10: "F10"
    case kVK_F11: "F11"
    case kVK_F12: "F12"
    default: "Key \(keyCode)"
    }
  }

  private static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
    var modifiers: UInt32 = 0
    if flags.contains(.command) {
      modifiers |= UInt32(cmdKey)
    }
    if flags.contains(.option) {
      modifiers |= UInt32(optionKey)
    }
    if flags.contains(.control) {
      modifiers |= UInt32(controlKey)
    }
    if flags.contains(.shift) {
      modifiers |= UInt32(shiftKey)
    }
    return modifiers
  }
}
