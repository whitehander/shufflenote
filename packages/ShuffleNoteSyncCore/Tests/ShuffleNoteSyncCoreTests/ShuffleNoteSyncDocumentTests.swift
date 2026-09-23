import XCTest
@testable import ShuffleNoteSyncCore

final class ShuffleNoteSyncDocumentTests: XCTestCase {
  func testSavesLoadsAndMergesDifferentInsertionsAcrossActors() throws {
    let base = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("actor-base"), text: "one two")
    let baseBytes = base.save()

    var phone = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("actor-phone"), savedBytes: baseBytes)
    var mac = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("actor-mac"), savedBytes: baseBytes)

    try phone.insert(" brave", at: 3)
    try mac.insert(" world", at: 7)

    var reloadedPhone = try ShuffleNoteSyncDocument(
      actor: ShuffleNoteSyncActor("actor-phone-restart"),
      savedBytes: phone.save()
    )
    let reloadedMac = try ShuffleNoteSyncDocument(
      actor: ShuffleNoteSyncActor("actor-mac-restart"),
      savedBytes: mac.save()
    )

    try reloadedPhone.merge(reloadedMac)

    XCTAssertEqual(try reloadedPhone.text, "one brave two world")
  }

  func testDeletionReplacementAndRestartConvergeDeterministically() throws {
    let seed = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("actor-seed"), text: "hello old world")
    let seedBytes = seed.save()

    var phone = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("actor-phone"), savedBytes: seedBytes)
    var mac = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("actor-mac"), savedBytes: seedBytes)

    try phone.delete(at: 6, length: 4)
    try mac.delete(at: 6, length: 3)
    try mac.insert("new", at: 6)

    var phoneAfterRestart = try ShuffleNoteSyncDocument(
      actor: ShuffleNoteSyncActor("actor-phone-restart"),
      savedBytes: phone.save()
    )
    let macAfterRestart = try ShuffleNoteSyncDocument(
      actor: ShuffleNoteSyncActor("actor-mac-restart"),
      savedBytes: mac.save()
    )

    try phoneAfterRestart.merge(macAfterRestart)

    XCTAssertEqual(try phoneAfterRestart.text, "hello newworld")
  }

  func testUtf8SavedMergedBytesReloadWithSameText() throws {
    let seedText = "기본 🌙"
    let insertionIndex = UInt64(seedText.count)
    let seed = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("actor-seed"), text: seedText)
    let seedBytes = seed.save()

    var phone = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("actor-phone"), savedBytes: seedBytes)
    var mac = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("actor-mac"), savedBytes: seedBytes)

    try phone.insert(" A", at: insertionIndex)
    try mac.insert(" B", at: insertionIndex)
    try phone.merge(mac)

    let mergedText = try phone.text
    var reloaded = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("actor-reader"), savedBytes: phone.save())

    XCTAssertEqual(try reloaded.text, mergedText)
    XCTAssertTrue(try reloaded.text.contains(seedText))
    XCTAssertTrue(try reloaded.text.contains("A"))
    XCTAssertTrue(try reloaded.text.contains("B"))

    try reloaded.replaceText(with: "수정 ✅")
    XCTAssertEqual(try reloaded.text, "수정 ✅")
  }
}
