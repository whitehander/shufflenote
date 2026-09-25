import XCTest
@testable import ShuffleNoteMac

final class SettingsLegacyCloudKitInventoryAdapterTests: XCTestCase {
  func testEnvironmentMismatchDoesNotAccessClient() async {
    let client = FakeInventoryClient()
    let adapter = SettingsLegacyCloudKitInventoryAdapter(signedEnvironment: .development, client: client)

    let result = await adapter.scan(selectedEnvironment: .production)

    guard case .environmentMismatch = result else { return XCTFail("Expected an environment mismatch") }
    let counts = await client.callCounts
    XCTAssertEqual(counts, .init())
  }

  func testSelectedEnvironmentRemainsExplicitInInventorySource() async {
    let client = FakeInventoryClient()
    let adapter = SettingsLegacyCloudKitInventoryAdapter(signedEnvironment: .production, client: client)

    let result = await adapter.scan(selectedEnvironment: .production)

    guard case .inventory(let inventoryResult) = result,
          case .available(let inventory) = inventoryResult.outcome else {
      return XCTFail("Expected a complete inventory")
    }
    XCTAssertEqual(inventory.sourceKind, "legacyCloudKit|production|\(String(repeating: "a", count: 64))")
    let counts = await client.callCounts
    XCTAssertEqual(counts, .init(account: 1, zone: 1, pages: 1))
  }

  func testDisplayDistinguishesAbsentAndIncompleteWithoutSensitiveDetails() async {
    let absentClient = FakeInventoryClient(zoneExists: false)
    let absentAdapter = SettingsLegacyCloudKitInventoryAdapter(signedEnvironment: .development, client: absentClient)
    let absentScan = await absentAdapter.scan(selectedEnvironment: .development)
    guard case .inventory(let absent) = absentScan else { return XCTFail("Expected an inventory result") }
    let absentText = SettingsLegacyCloudKitInventoryDisplay.summary(absent, environment: .development)
    XCTAssertTrue(absentText.contains("자료 영역이 없습니다"))

    let failedClient = FakeInventoryClient(accountError: .readFailed)
    let failedAdapter = SettingsLegacyCloudKitInventoryAdapter(signedEnvironment: .development, client: failedClient)
    let failedScan = await failedAdapter.scan(selectedEnvironment: .development)
    guard case .inventory(let failed) = failedScan else { return XCTFail("Expected an inventory result") }
    let failedText = SettingsLegacyCloudKitInventoryDisplay.summary(failed, environment: .development)
    XCTAssertTrue(failedText.contains("불완전합니다"))
    XCTAssertFalse(failedText.contains("private-account-id"))
    XCTAssertFalse(failedText.contains("PRIVATE NOTE BODY"))
    XCTAssertFalse(failedText.contains("0123456789abcdef"))
  }
}

private actor FakeInventoryClient: LegacyCloudKitInventoryClient {
  struct CallCounts: Equatable {
    var account = 0
    var zone = 0
    var pages = 0
  }

  private let zoneExists: Bool
  private let accountError: LegacyCloudKitInventoryClientError?
  private var storedCallCounts = CallCounts()
  var callCounts: CallCounts { storedCallCounts }

  init(zoneExists: Bool = true, accountError: LegacyCloudKitInventoryClientError? = nil) {
    self.zoneExists = zoneExists
    self.accountError = accountError
  }

  func accountFingerprint() async throws -> String {
    storedCallCounts.account += 1
    if let accountError { throw accountError }
    return String(repeating: "a", count: 64)
  }

  func legacyZoneExists() async throws -> Bool {
    storedCallCounts.zone += 1
    return zoneExists
  }

  func fetchPage(after cursor: String?) async throws -> LegacyCloudKitInventoryPage {
    storedCallCounts.pages += 1
    return .init(records: [])
  }
}
