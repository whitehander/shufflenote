import Carbon.HIToolbox
import XCTest
@testable import ShuffleNoteMac

@MainActor
final class AppPreferencesTests: XCTestCase {
  func testPreferredAppearanceDefaultsToSystemAndDoesNotPersistUntilChanged() {
    let currentName = "AppPreferencesTests-current-\(UUID().uuidString)"
    let current = UserDefaults(suiteName: currentName)!
    defer {
      current.removePersistentDomain(forName: currentName)
    }

    let preferences = AppPreferences(defaults: current)

    XCTAssertEqual(preferences.preferredAppearance, .system)
    XCTAssertNil(current.object(forKey: "preferredAppearance"))
  }

  func testPreferredAppearancePersistsLightAndDarkSelections() {
    let currentName = "AppPreferencesTests-current-\(UUID().uuidString)"
    let current = UserDefaults(suiteName: currentName)!
    defer {
      current.removePersistentDomain(forName: currentName)
    }

    let preferences = AppPreferences(defaults: current)

    preferences.preferredAppearance = .dark
    XCTAssertEqual(current.string(forKey: "preferredAppearance"), "dark")

    preferences.preferredAppearance = .light
    XCTAssertEqual(current.string(forKey: "preferredAppearance"), "light")
  }

  func testInvalidPreferredAppearanceFallsBackToSystem() {
    let currentName = "AppPreferencesTests-current-\(UUID().uuidString)"
    let current = UserDefaults(suiteName: currentName)!
    defer {
      current.removePersistentDomain(forName: currentName)
    }
    current.set("solarized", forKey: "preferredAppearance")

    let preferences = AppPreferences(defaults: current)

    XCTAssertEqual(preferences.preferredAppearance, .system)
  }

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
    legacy.set(true, forKey: "launchAtLoginEnabled")
    legacy.set(false, forKey: "showMainWindowAtLoginLaunch")

    let preferences = AppPreferences(defaults: current, legacyDefaults: legacy)

    XCTAssertEqual(preferences.quickCloseMode, .delayed)
    XCTAssertEqual(preferences.quickReopenDelaySeconds, 75.0)
    XCTAssertEqual(preferences.showMainWindowHotKey.keyCode, UInt32(kVK_ANSI_G))
    XCTAssertEqual(preferences.showMainWindowHotKey.modifiers, UInt32(cmdKey | controlKey))
    XCTAssertEqual(preferences.toggleQuickInputHotKey.keyCode, UInt32(kVK_ANSI_H))
    XCTAssertEqual(preferences.toggleQuickInputHotKey.modifiers, UInt32(cmdKey | optionKey))
    XCTAssertTrue(preferences.iCloudSyncEnabled)
    XCTAssertTrue(preferences.launchAtLoginEnabled)
    XCTAssertFalse(preferences.showMainWindowAtLoginLaunch)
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

  func testLoginLaunchWindowIsVisibleByDefault() {
    let currentName = "AppPreferencesTests-current-\(UUID().uuidString)"
    let current = UserDefaults(suiteName: currentName)!
    defer {
      current.removePersistentDomain(forName: currentName)
    }

    let preferences = AppPreferences(defaults: current)

    XCTAssertFalse(preferences.launchAtLoginEnabled)
    XCTAssertTrue(preferences.showMainWindowAtLoginLaunch)
  }

  func testEditorActionOrderDefaultsPersistsAndReloads() {
    let name = "AppPreferencesTests-actions-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }

    let preferences = AppPreferences(defaults: defaults)
    XCTAssertEqual(preferences.editorActionOrder, EditorActionID.defaultOrder)

    preferences.editorActionOrder = EditorActionID.reorder(preferences.editorActionOrder, index: 1, offset: -1)
    XCTAssertEqual(defaults.stringArray(forKey: "editorActionOrder"), ["cut", "copy", "delete", "share", "plusOne", "minusOne", "find", "undo", "redo"])
    XCTAssertEqual(AppPreferences(defaults: defaults).editorActionOrder, preferences.editorActionOrder)
  }

  func testEditorActionOrderDropsUnknownAndDuplicateValuesAndHonorsMoveBoundaries() {
    let name = "AppPreferencesTests-actions-invalid-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    defaults.set(["find", "copy", "find", "unknown"], forKey: "editorActionOrder")

    let preferences = AppPreferences(defaults: defaults)
    XCTAssertEqual(preferences.editorActionOrder, [.find, .copy, .cut, .delete, .share, .plusOne, .minusOne, .undo, .redo])
    XCTAssertEqual(EditorActionID.reorder(preferences.editorActionOrder, index: 0, offset: -1), preferences.editorActionOrder)
    XCTAssertEqual(EditorActionID.reorder(preferences.editorActionOrder, index: 8, offset: 1), preferences.editorActionOrder)
  }

}
