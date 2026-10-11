import XCTest
@testable import ShuffleNoteSyncCore

final class ShuffleNoteSyncDocumentTests: XCTestCase {
  func testSharedHistoryDistinguishesDescendantsFromIndependentSameTextSeeds() throws {
    let base = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("base"), text: "same text")
    var descendant = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("mac"), savedBytes: base.save())
    try descendant.insert(" edited", at: 9)
    let independent = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("phone"), text: "same text")
    XCTAssertTrue(base.sharesTextHistory(with: descendant))
    XCTAssertTrue(descendant.sharesTextHistory(with: base))
    XCTAssertFalse(base.sharesTextHistory(with: independent))
    let sameActorIndependent = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("base"), text: "different seed")
    XCTAssertFalse(base.sharesTextHistory(with: sameActorIndependent))
    let reopened = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("reopened"), savedBytes: descendant.save())
    XCTAssertTrue(base.sharesTextHistory(with: reopened))
  }

  func testSeedSHA256UsesStableUTF8HexEncoding() {
    XCTAssertEqual(
      ShuffleNoteSyncSeedHash.sha256("abc"),
      "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    )
    XCTAssertEqual(ShuffleNoteSyncSeedHash.sha256("삭제"), "6139b6c3ed73cd4aa3849fcf25698abce9b6d870ddb9fcb0565ad1372a97c06c")
    XCTAssertEqual(ShuffleNoteSyncSeedHash.sha256(""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
  }

  func testSavesLoadsAndMergesDifferentInsertionsAcrossActors() throws {
    let base = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("actor-base"), text: "one two")
    let baseBytes = base.save()

    var phone = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("actor-phone"), savedBytes: baseBytes)
    var mac = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("actor-mac"), savedBytes: baseBytes)

    try phone.insert(" brave", at: 3)
    try mac.insert(" world", at: 7)

    var reloadedPhone = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("actor-phone"), savedBytes: phone.save())
    var reloadedMac = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("actor-mac"), savedBytes: mac.save())

    try reloadedPhone.merge(reloadedMac)
    try reloadedMac.merge(reloadedPhone)

    XCTAssertEqual(try reloadedPhone.text, "one brave two world")
    XCTAssertEqual(try reloadedMac.text, try reloadedPhone.text)

    var phoneAfterSecondRestart = try ShuffleNoteSyncDocument(
      actor: ShuffleNoteSyncActor("actor-phone"),
      savedBytes: reloadedPhone.save()
    )
    var macAfterSecondRestart = try ShuffleNoteSyncDocument(
      actor: ShuffleNoteSyncActor("actor-mac"),
      savedBytes: reloadedMac.save()
    )
    try phoneAfterSecondRestart.insert("!", at: UInt64(try phoneAfterSecondRestart.text.unicodeScalars.count))
    try macAfterSecondRestart.merge(phoneAfterSecondRestart)
    try phoneAfterSecondRestart.merge(macAfterSecondRestart)
    XCTAssertEqual(try phoneAfterSecondRestart.text, "one brave two world!")
    XCTAssertEqual(try macAfterSecondRestart.text, try phoneAfterSecondRestart.text)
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
      actor: ShuffleNoteSyncActor("actor-phone"),
      savedBytes: phone.save()
    )
    let macAfterRestart = try ShuffleNoteSyncDocument(
      actor: ShuffleNoteSyncActor("actor-mac"),
      savedBytes: mac.save()
    )

    try phoneAfterRestart.merge(macAfterRestart)

    XCTAssertEqual(try phoneAfterRestart.text, "hello newworld")
  }

  func testMinimalReplacementUsesOneScalarRangeAndPreservesExactUnicode() throws {
    let cases: [(String, String)] = [
      ("", "start"),
      ("start", ""),
      ("prefix middle suffix", "prefix inserted suffix"),
      ("a\r\n👨‍👩‍👧‍👦 blank\n\nend", "a\r\n👨‍👩‍👧‍👦 changed\n\nend"),
      ("😀left👩🏽‍💻right", "😀left🧑‍🚀right"),
      ("tail🫶", "tail🫶 and more")
    ]

    for (original, replacement) in cases {
      var document = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("minimal-case"), text: original)
      try document.replaceTextMinimally(with: replacement)
      XCTAssertEqual(Array(try document.text.unicodeScalars), Array(replacement.unicodeScalars))
    }
  }

  func testMinimalReplacementNoOpsOnlyForScalarIdenticalText() throws {
    let original = "café 👨‍👩‍👧‍👦\r\n"
    var unchanged = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("minimal-noop"), text: original)
    let originalBytes = unchanged.save()
    try unchanged.replaceTextMinimally(with: original)
    XCTAssertEqual(unchanged.save(), originalBytes)

    let precomposed = "é"
    let decomposed = "e\u{301}"
    XCTAssertEqual(precomposed, decomposed, "Swift String equality is canonically equivalent here.")
    var normalized = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("minimal-normalization"), text: precomposed)
    try normalized.replaceTextMinimally(with: decomposed)
    XCTAssertEqual(Array(try normalized.text.unicodeScalars), Array(decomposed.unicodeScalars))
    XCTAssertNotEqual(Array(try normalized.text.unicodeScalars), Array(precomposed.unicodeScalars))
  }

  func testMinimalReplacementMergesSeparateRelatedActorEditsAndKeepsCursor() throws {
    let base = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("minimal-merge-base"), text: "one two three four")
    var left = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("minimal-merge-left"), savedBytes: base.save())
    var right = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("minimal-merge-right"), savedBytes: base.save())
    let leftCursor = try left.cursor(at: 8)
    let rightCursor = try right.cursor(at: 8)

    try left.replaceTextMinimally(with: "one TWO three four")
    try right.replaceTextMinimally(with: "one two three FOUR")
    XCTAssertTrue(base.sharesTextHistory(with: left))
    XCTAssertTrue(base.sharesTextHistory(with: right))

    try left.merge(right)
    try right.merge(left)
    XCTAssertEqual(try left.text, "one TWO three FOUR")
    XCTAssertEqual(try right.text, try left.text)
    XCTAssertEqual(try left.position(of: leftCursor), 8)
    XCTAssertEqual(try right.position(of: rightCursor), 8)
  }

  func testUnicodeScalarOffsetsSurviveReloadAndPreserveUnicode() throws {
    let seedText = "A🌙가e\u{301}👨‍👩‍👧‍👦Z"
    let seed = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("actor-seed"), text: seedText)
    let seedBytes = seed.save()

    var phone = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("actor-phone"), savedBytes: seedBytes)
    var mac = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("actor-mac"), savedBytes: seedBytes)

    // Scalar offset 2 is immediately after A + the moon emoji.
    try phone.insert("한", at: 2)
    try mac.insert("日", at: 2)
    try phone.merge(mac)
    try mac.merge(phone)

    XCTAssertEqual(try phone.text, try mac.text)
    var reloaded = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("actor-reader"), savedBytes: phone.save())

    XCTAssertEqual(try reloaded.text, try phone.text)
    XCTAssertTrue(try reloaded.text.hasPrefix("A🌙"))
    XCTAssertTrue(try reloaded.text.contains("한日가e\u{301}👨‍👩‍👧‍👦Z"))

    // Delete the moon emoji as one Unicode scalar.
    try reloaded.delete(at: 1, length: 1)
    XCTAssertFalse(try reloaded.text.contains("🌙"))
    XCTAssertTrue(try reloaded.text.contains("👨‍👩‍👧‍👦"))

    try reloaded.replaceText(with: "수정 ✅")
    XCTAssertEqual(try reloaded.text, "수정 ✅")
  }

  func testCursorTracksSelectionAcrossAConcurrentRemoteInsertion() throws {
    let seed = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("actor-seed"), text: "기준 문장")
    let seedBytes = seed.save()

    var phone = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("actor-phone"), savedBytes: seedBytes)
    var mac = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("actor-mac"), savedBytes: seedBytes)

    // The cursor is created at the caret before the local edit. It must resolve
    // after the remote append without guessing from UTF-16 string diffs.
    let caret = try phone.cursor(at: 2)
    try phone.insert("ㅎ", at: 2)
    try mac.insert(" [REMOTE-P1A]", at: UInt64(try mac.text.unicodeScalars.count))
    try phone.merge(mac)

    XCTAssertEqual(try phone.text, "기준ㅎ 문장 [REMOTE-P1A]")
    XCTAssertEqual(try phone.position(of: caret), 3)
  }

}
