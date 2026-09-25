import Foundation
import XCTest
@testable import ShuffleNoteMac

final class LegacyCloudKitMigrationInventoryTests: XCTestCase {
  private let accountFingerprint = String(repeating: "a", count: 64)

  func testEnvironmentMustBeConfiguredBeforeAnyClientAccess() async {
    let client = FakeLegacyCloudKitClient()

    let result = await LegacyCloudKitMigrationInventorySource(environment: nil, client: client).scan()

    XCTAssertUnavailable(result, reason: .environmentNotConfigured)
    let calls = await client.callCounts
    XCTAssertEqual(calls.account, 0)
    XCTAssertEqual(calls.zone, 0)
    XCTAssertEqual(calls.pages, 0)
  }

  func testUnavailableAccountAndPermissionFailureRemainDistinct() async {
    let accountClient = FakeLegacyCloudKitClient(accountError: .accountUnavailable)
    let accountResult = await source(accountClient).scan()
    XCTAssertUnavailable(accountResult, reason: .accountUnavailable)

    let permissionClient = FakeLegacyCloudKitClient(zoneError: .permissionDenied)
    let permissionResult = await source(permissionClient).scan()
    XCTAssertUnavailable(permissionResult, reason: .permissionDenied)
  }

  func testAbsentZoneIsDistinctFromAnExistingEmptyZone() async {
    let absentClient = FakeLegacyCloudKitClient(zoneExists: false)
    let absentResult = await source(absentClient).scan()
    guard case .absent = absentResult.outcome else { return XCTFail("Expected absent legacy zone") }
    XCTAssertEqual(absentResult.recordCount, 0)
    let absentCalls = await absentClient.callCounts
    XCTAssertEqual(absentCalls.pages, 0)

    let emptyClient = FakeLegacyCloudKitClient(zoneExists: true, pages: [.init(records: [])])
    let emptyResult = await source(emptyClient).scan()
    guard case .available(let inventory) = emptyResult.outcome else { return XCTFail("Expected an empty inventory") }
    XCTAssertTrue(inventory.items.isEmpty)
    XCTAssertEqual(emptyResult.recordCount, 0)
    let emptyCalls = await emptyClient.callCounts
    XCTAssertEqual(emptyCalls.pages, 1)
  }

  func testReadsEveryPageAndRecordsLogicalTombstonesWithoutExposingBodiesOrIDsInSummary() async {
    let secretBody = "SECRET legacy body that must never appear in a summary"
    let liveID = "legacy-note-id-private"
    let tombstoneID = "legacy-deleted-id-private"
    let client = FakeLegacyCloudKitClient(pages: [
      .init(records: [.init(
        documentID: liveID, content: secretBody, createdAt: 12, updatedAt: 19,
        likeScore: 3, characterCount: 42, wordCount: 7, isTombstone: false
      )], nextCursor: "synthetic-page-2"),
      .init(records: [.init(
        documentID: tombstoneID, content: nil, createdAt: 5, updatedAt: 20,
        likeScore: nil, characterCount: nil, wordCount: nil, isTombstone: true
      )])
    ])

    let result = await source(client).scan()

    guard case .available(let inventory) = result.outcome else { return XCTFail("Expected a complete inventory") }
    XCTAssertEqual(inventory.sourceKind, "legacyCloudKit|development|\(accountFingerprint)")
    XCTAssertEqual(inventory.items.map(\.documentID), [tombstoneID, liveID].sorted())
    XCTAssertEqual(inventory.items.filter(\.isTombstone).map(\.documentID), [tombstoneID])
    XCTAssertEqual(result.recordCount, 2)
    XCTAssertEqual(result.tombstoneCount, 1)
    XCTAssertTrue(result.blockers.isEmpty)
    let cursors = await client.requestedCursors
    XCTAssertEqual(cursors, [nil, "synthetic-page-2"])
    XCTAssertFalse(result.safeDisplaySummary.contains(secretBody))
    XCTAssertFalse(result.safeDisplaySummary.contains(liveID))
    XCTAssertFalse(result.safeDisplaySummary.contains(tombstoneID))
  }

  func testPhysicalDeletionIsNotInventedAsATombstone() async {
    let client = FakeLegacyCloudKitClient(pages: [.init(records: [])])

    let result = await source(client).scan()

    guard case .available(let inventory) = result.outcome else { return XCTFail("Expected a complete inventory") }
    XCTAssertTrue(inventory.items.isEmpty)
    XCTAssertEqual(result.tombstoneCount, 0)
  }

  func testDuplicateAndMalformedRecordsBlockACompleteInventoryWithoutReturningRawIDs() async {
    let repeatedID = "duplicate-id-private"
    let malformedID = "malformed-id-private"
    let client = FakeLegacyCloudKitClient(pages: [.init(records: [
      .init(documentID: repeatedID, content: "first", createdAt: 1, updatedAt: 1,
            likeScore: 0, characterCount: 5, wordCount: 1, isTombstone: false),
      .init(documentID: repeatedID, content: "second", createdAt: 2, updatedAt: 2,
            likeScore: 0, characterCount: 6, wordCount: 1, isTombstone: false),
      .init(documentID: malformedID, content: nil, createdAt: 3, updatedAt: 3,
            likeScore: nil, characterCount: nil, wordCount: nil, isTombstone: false)
    ])])

    let result = await source(client).scan()

    XCTAssertUnavailable(result, reason: .readFailed)
    XCTAssertEqual(result.blockers.map(\.reason), [.duplicateID, .malformedRecord])
    XCTAssertFalse(result.safeDisplaySummary.contains(repeatedID))
    XCTAssertFalse(result.safeDisplaySummary.contains(malformedID))
  }

  private func source(_ client: FakeLegacyCloudKitClient) -> LegacyCloudKitMigrationInventorySource {
    .init(environment: .development, client: client)
  }

  private func XCTAssertUnavailable(
    _ result: LegacyCloudKitMigrationInventoryResult,
    reason: LegacyCloudKitInventoryUnavailableReason,
    file: StaticString = #filePath,
    line: UInt = #line
  ) {
    guard case .unavailable(let actual) = result.outcome else {
      return XCTFail("Expected unavailable inventory", file: file, line: line)
    }
    XCTAssertEqual(actual, reason, file: file, line: line)
  }
}

private actor FakeLegacyCloudKitClient: LegacyCloudKitInventoryClient {
  struct CallCounts { var account = 0; var zone = 0; var pages = 0 }

  private let fingerprint: String
  private let zonePresent: Bool
  private let accountError: LegacyCloudKitInventoryClientError?
  private let zoneError: LegacyCloudKitInventoryClientError?
  private let pages: [LegacyCloudKitInventoryPage]
  private var pageIndex = 0
  private(set) var requestedCursors: [String?] = []
  private(set) var callCounts = CallCounts()

  init(
    fingerprint: String = String(repeating: "a", count: 64),
    zoneExists: Bool = true,
    accountError: LegacyCloudKitInventoryClientError? = nil,
    zoneError: LegacyCloudKitInventoryClientError? = nil,
    pages: [LegacyCloudKitInventoryPage] = [.init(records: [])]
  ) {
    self.fingerprint = fingerprint
    zonePresent = zoneExists
    self.accountError = accountError
    self.zoneError = zoneError
    self.pages = pages
  }

  func accountFingerprint() async throws -> String {
    callCounts.account += 1
    if let accountError { throw accountError }
    return fingerprint
  }

  func legacyZoneExists() async throws -> Bool {
    callCounts.zone += 1
    if let zoneError { throw zoneError }
    return zonePresent
  }

  func fetchPage(after cursor: String?) async throws -> LegacyCloudKitInventoryPage {
    callCounts.pages += 1
    requestedCursors.append(cursor)
    guard pages.indices.contains(pageIndex) else { throw LegacyCloudKitInventoryClientError.readFailed }
    defer { pageIndex += 1 }
    return pages[pageIndex]
  }
}
