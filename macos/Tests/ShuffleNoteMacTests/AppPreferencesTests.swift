import Carbon.HIToolbox
import XCTest
@testable import ShuffleNoteMac

@MainActor
final class AppPreferencesTests: XCTestCase {
  func testMigratesLegacyMacBundleDefaultsWhenCurrentDomainIsEmpty() {
    let currentName = "AppPreferencesTests-current-\(UUID().uuidString)"
    let legacyName = "AppPreferencesTests-legacy-\(UUID().uuidString)"
    let current = UserDefaults(suiteName: currentName)!
    let legacy = UserDefaults(suiteName: legacyName)!
    defer {
      current.removePersistentDomain(forName: currentName)
      legacy.removePersistentDomain(forName: legacyName)
    }

    legacy.set(QuickCloseMode.delayed.rawValue, forKey: "quickCloseMode")
    legacy.set(75.0, forKey: "quickReopenDelaySeconds")
    legacy.set(Int(kVK_ANSI_G), forKey: "showMainWindowHotKeyCode")
    legacy.set(Int(cmdKey | controlKey), forKey: "showMainWindowHotKeyModifiers")
    legacy.set(Int(kVK_ANSI_H), forKey: "toggleQuickInputHotKeyCode")
    legacy.set(Int(cmdKey | optionKey), forKey: "toggleQuickInputHotKeyModifiers")
    legacy.set(true, forKey: "iCloudSyncEnabled")
    legacy.set(NoteListTimestampMode.createdAt.rawValue, forKey: "noteListTimestampMode")

    let preferences = AppPreferences(defaults: current, legacyDefaults: legacy)

    XCTAssertEqual(preferences.quickCloseMode, .delayed)
    XCTAssertEqual(preferences.quickReopenDelaySeconds, 75.0)
    XCTAssertEqual(preferences.showMainWindowHotKey.keyCode, UInt32(kVK_ANSI_G))
    XCTAssertEqual(preferences.showMainWindowHotKey.modifiers, UInt32(cmdKey | controlKey))
    XCTAssertEqual(preferences.toggleQuickInputHotKey.keyCode, UInt32(kVK_ANSI_H))
    XCTAssertEqual(preferences.toggleQuickInputHotKey.modifiers, UInt32(cmdKey | optionKey))
    XCTAssertTrue(preferences.iCloudSyncEnabled)
    XCTAssertEqual(preferences.noteListTimestampMode, .createdAt)
    XCTAssertTrue(current.bool(forKey: "legacyMacBundleDefaultsMigrated"))
  }

  func testKeepsCurrentDefaultsWhenLegacyDomainAlsoHasValues() {
    let currentName = "AppPreferencesTests-current-\(UUID().uuidString)"
    let legacyName = "AppPreferencesTests-legacy-\(UUID().uuidString)"
    let current = UserDefaults(suiteName: currentName)!
    let legacy = UserDefaults(suiteName: legacyName)!
    defer {
      current.removePersistentDomain(forName: currentName)
      legacy.removePersistentDomain(forName: legacyName)
    }

    current.set(QuickCloseMode.immediate.rawValue, forKey: "quickCloseMode")
    current.set(15.0, forKey: "quickReopenDelaySeconds")
    legacy.set(QuickCloseMode.delayed.rawValue, forKey: "quickCloseMode")
    legacy.set(75.0, forKey: "quickReopenDelaySeconds")

    let preferences = AppPreferences(defaults: current, legacyDefaults: legacy)

    XCTAssertEqual(preferences.quickCloseMode, .immediate)
    XCTAssertEqual(preferences.quickReopenDelaySeconds, 15.0)
  }

  func testDefaultsNoteListTimestampModeToUpdatedAt() {
    let currentName = "AppPreferencesTests-current-\(UUID().uuidString)"
    let current = UserDefaults(suiteName: currentName)!
    defer {
      current.removePersistentDomain(forName: currentName)
    }

    let preferences = AppPreferences(defaults: current, legacyDefaults: nil)

    XCTAssertEqual(preferences.noteListTimestampMode, .updatedAt)
  }

  func testPersistsNoteListTimestampMode() {
    let currentName = "AppPreferencesTests-current-\(UUID().uuidString)"
    let current = UserDefaults(suiteName: currentName)!
    defer {
      current.removePersistentDomain(forName: currentName)
    }

    let preferences = AppPreferences(defaults: current, legacyDefaults: nil)

    preferences.noteListTimestampMode = .createdAt

    XCTAssertEqual(current.string(forKey: "noteListTimestampMode"), NoteListTimestampMode.createdAt.rawValue)
    XCTAssertEqual(AppPreferences(defaults: current, legacyDefaults: nil).noteListTimestampMode, .createdAt)
  }
}
