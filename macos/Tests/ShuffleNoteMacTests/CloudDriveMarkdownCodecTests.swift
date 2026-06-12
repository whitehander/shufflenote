import XCTest
@testable import ShuffleNoteMac

final class CloudDriveMarkdownCodecTests: XCTestCase {
  func testDecodesIPhoneMarkdownWithDecimalMillisecondTimestamps() throws {
    let markdown = """
    ---
    id: iphone-note
    createdAt: 1781142789607.0
    updatedAt: 1781142789607.0
    likeScore: 0
    characterCount: 23
    wordCount: 4
    latitude: 37.64194132516929
    longitude: 126.92297631575356
    ---

    야끼소바빵
    마라고로케
    순수롤
    맥시칠리핫독
    """

    let note = try XCTUnwrap(
      CloudDriveMarkdownCodec.decode(
        markdown: markdown,
        fileID: "iphone-note",
        fallbackTimestamp: 1
      )
    )

    XCTAssertEqual(note.id, "iphone-note")
    XCTAssertEqual(note.createdAt, 1_781_142_789_607)
    XCTAssertEqual(note.updatedAt, 1_781_142_789_607)
    XCTAssertEqual(note.content, "야끼소바빵\n마라고로케\n순수롤\n맥시칠리핫독")
  }

  func testOutOfRangeDecimalTimestampIsIgnoredWithoutCrashing() {
    let markdown = """
    ---
    id: out-of-range
    createdAt: 1e20
    updatedAt: 1e20
    likeScore: 0
    characterCount: 4
    wordCount: 1
    ---

    테스트
    """

    let note = CloudDriveMarkdownCodec.decode(
      markdown: markdown,
      fileID: "out-of-range",
      fallbackTimestamp: 1
    )

    XCTAssertNil(note)
  }

  func testMalformedFrontmatterIsIgnoredButPlainMarkdownImportsAsExternalNote() {
    let malformed = """
    ---
    id: broken
    createdAt: not-a-number
    ---

    This should be ignored.
    """

    let malformedNote = CloudDriveMarkdownCodec.decode(
      markdown: malformed,
      fileID: "broken",
      fallbackTimestamp: 1_000
    )
    XCTAssertNil(malformedNote)

    let plain = "A plain **Markdown** note\nwith no app metadata."
    let imported = CloudDriveMarkdownCodec.decode(
      markdown: plain,
      fileID: "external-note",
      fallbackTimestamp: 2_000
    )

    XCTAssertEqual(imported?.id, "external-note")
    XCTAssertEqual(imported?.content, plain)
    XCTAssertEqual(imported?.createdAt, 2_000)
    XCTAssertEqual(imported?.updatedAt, 2_000)
    XCTAssertEqual(imported?.likeScore, 0)
    XCTAssertEqual(imported?.characterCount, plain.count)
    XCTAssertEqual(imported?.wordCount, 8)
  }
}
