import XCTest
@testable import ShuffleNoteMac

final class CloudDriveMarkdownCodecTests: XCTestCase {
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
