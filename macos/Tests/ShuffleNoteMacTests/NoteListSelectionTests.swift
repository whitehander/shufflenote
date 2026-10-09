import XCTest
@testable import ShuffleNoteMac

final class NoteListSelectionTests: XCTestCase {
  private let visible = ["A", "B", "C", "D", "E"]

  func testCommandClickAddsAndRemovesIndividualNotes() {
    var selection = NoteListSelection()

    XCTAssertEqual(selection.apply(id: "B", intent: .replace, visibleIDs: visible), "B")
    XCTAssertEqual(selection.apply(id: "D", intent: .toggle, visibleIDs: visible), "D")
    XCTAssertEqual(selection.selectedIDs, ["B", "D"])
    XCTAssertEqual(selection.anchorID, "D")

    XCTAssertNil(selection.apply(id: "B", intent: .toggle, visibleIDs: visible))
    XCTAssertEqual(selection.selectedIDs, ["D"])
    XCTAssertEqual(selection.anchorID, "B")
  }

  func testShiftClickReplacesRangeAndKeepsAnchor() {
    var selection = NoteListSelection()

    _ = selection.apply(id: "B", intent: .replace, visibleIDs: visible)
    XCTAssertEqual(selection.apply(id: "E", intent: .range, visibleIDs: visible), "E")
    XCTAssertEqual(selection.selectedIDs, ["B", "C", "D", "E"])
    XCTAssertEqual(selection.anchorID, "B")

    XCTAssertEqual(selection.apply(id: "C", intent: .range, visibleIDs: visible), "C")
    XCTAssertEqual(selection.selectedIDs, ["B", "C"])
    XCTAssertEqual(selection.anchorID, "B")
  }

  func testReverseRangeUsesVisibleOrder() {
    var selection = NoteListSelection()

    _ = selection.apply(id: "D", intent: .replace, visibleIDs: visible)
    XCTAssertEqual(selection.apply(id: "B", intent: .range, visibleIDs: visible), "B")

    XCTAssertEqual(selection.selectedIDs, ["B", "C", "D"])
    XCTAssertEqual(selection.anchorID, "D")
  }

  func testCommandShiftAddsRangeToExistingSelection() {
    var selection = NoteListSelection()

    _ = selection.apply(id: "B", intent: .replace, visibleIDs: visible)
    _ = selection.apply(id: "E", intent: .toggle, visibleIDs: visible)
    XCTAssertEqual(selection.apply(id: "C", intent: .addRange, visibleIDs: visible), "C")

    XCTAssertEqual(selection.selectedIDs, ["B", "C", "D", "E"])
    XCTAssertEqual(selection.anchorID, "E")
  }

  func testToggleCanClearLastSelectionWhileKeepingAnchor() {
    var selection = NoteListSelection()

    _ = selection.apply(id: "B", intent: .replace, visibleIDs: visible)
    XCTAssertNil(selection.apply(id: "B", intent: .toggle, visibleIDs: visible))

    XCTAssertTrue(selection.selectedIDs.isEmpty)
    XCTAssertEqual(selection.anchorID, "B")
  }

  func testMissingAnchorFallsBackToClickedNote() {
    var selection = NoteListSelection()

    XCTAssertEqual(selection.apply(id: "C", intent: .range, visibleIDs: visible), "C")

    XCTAssertEqual(selection.selectedIDs, ["C"])
    XCTAssertEqual(selection.anchorID, "C")
  }

  func testReconcileDropsHiddenSelectionAndAnchor() {
    var selection = NoteListSelection(selectedIDs: ["A", "E"], anchorID: "E")

    selection.reconcile(visibleIDs: ["A", "B", "C"])
    XCTAssertEqual(selection.selectedIDs, ["A"])
    XCTAssertNil(selection.anchorID)

    XCTAssertEqual(selection.apply(id: "C", intent: .range, visibleIDs: ["A", "B", "C"]), "C")
    XCTAssertEqual(selection.selectedIDs, ["C"])
    XCTAssertEqual(selection.anchorID, "C")
  }

  func testRangeUsesCurrentVisibleOrder() {
    var selection = NoteListSelection()

    _ = selection.apply(id: "B", intent: .replace, visibleIDs: visible)
    XCTAssertEqual(selection.apply(id: "E", intent: .range, visibleIDs: ["E", "D", "C", "B", "A"]), "E")

    XCTAssertEqual(selection.selectedIDs, ["B", "C", "D", "E"])
    XCTAssertEqual(selection.anchorID, "B")
  }

  func testUnknownClickDoesNotChangeState() {
    var selection = NoteListSelection(selectedIDs: ["B"], anchorID: "B")

    XCTAssertNil(selection.apply(id: "X", intent: .replace, visibleIDs: visible))

    XCTAssertEqual(selection.selectedIDs, ["B"])
    XCTAssertEqual(selection.anchorID, "B")
  }

  func testReconcileIsIdempotentAndClearsEmptyVisibleSet() {
    var selection = NoteListSelection(selectedIDs: ["B", "D"], anchorID: "D")

    selection.reconcile(visibleIDs: visible)
    let reconciled = selection
    selection.reconcile(visibleIDs: visible)
    XCTAssertEqual(selection, reconciled)

    selection.reconcile(visibleIDs: [])
    XCTAssertTrue(selection.selectedIDs.isEmpty)
    XCTAssertNil(selection.anchorID)
  }

  func testDeletionFailureKeepsState() {
    var selection = NoteListSelection(selectedIDs: ["B", "D"], anchorID: "B")

    let result = selection.reconcileAfterDeletion(
      deletedID: "B",
      remainingStoreIDs: ["A", "B", "C", "D", "E"],
      visibleIDs: visible,
      replacementID: "C"
    )

    XCTAssertFalse(result)
    XCTAssertEqual(selection.selectedIDs, ["B", "D"])
    XCTAssertEqual(selection.anchorID, "B")
  }

  func testDeletionSuccessKeepsRemainingSelectionWithoutAutoAddingReplacement() {
    var selection = NoteListSelection(selectedIDs: ["B", "D"], anchorID: "B")

    let result = selection.reconcileAfterDeletion(
      deletedID: "B",
      remainingStoreIDs: ["A", "C", "D", "E"],
      visibleIDs: ["A", "C", "D", "E"],
      replacementID: "C"
    )

    XCTAssertTrue(result)
    XCTAssertEqual(selection.selectedIDs, ["D"])
    XCTAssertNil(selection.anchorID)
  }

  func testDeletionSuccessSelectsReplacementWhenSelectionBecomesEmpty() {
    var selection = NoteListSelection(selectedIDs: ["B"], anchorID: "B")

    let result = selection.reconcileAfterDeletion(
      deletedID: "B",
      remainingStoreIDs: ["A", "C"],
      visibleIDs: ["A", "C"],
      replacementID: "C"
    )

    XCTAssertTrue(result)
    XCTAssertEqual(selection.selectedIDs, ["C"])
    XCTAssertEqual(selection.anchorID, "C")
  }

  func testBulkDeletionRemovesAllDeletedIDsAndSelectsReplacement() {
    var selection = NoteListSelection(selectedIDs: ["B", "D"], anchorID: "D")

    let deletedIDs = selection.reconcileAfterDeletions(
      expectedDeletedIDs: ["B", "D"],
      remainingStoreIDs: ["A", "C", "E"],
      visibleIDs: ["A", "C", "E"],
      replacementID: "E"
    )

    XCTAssertEqual(deletedIDs, ["B", "D"])
    XCTAssertEqual(selection.selectedIDs, ["E"])
    XCTAssertEqual(selection.anchorID, "E")
  }

  func testBulkDeletionKeepsNotesWhoseDeletionFailedSelected() {
    var selection = NoteListSelection(selectedIDs: ["B", "D"], anchorID: "D")

    let deletedIDs = selection.reconcileAfterDeletions(
      expectedDeletedIDs: ["B", "D"],
      remainingStoreIDs: ["A", "C", "D", "E"],
      visibleIDs: ["A", "C", "D", "E"],
      replacementID: "E"
    )

    XCTAssertEqual(deletedIDs, ["B"])
    XCTAssertEqual(selection.selectedIDs, ["D"])
    XCTAssertEqual(selection.anchorID, "D")
  }

  func testDeletingLastVisibleNoteLeavesSelectionEmpty() {
    var selection = NoteListSelection(selectedIDs: ["B"], anchorID: "B")

    let result = selection.reconcileAfterDeletion(
      deletedID: "B",
      remainingStoreIDs: [],
      visibleIDs: [],
      replacementID: nil
    )

    XCTAssertTrue(result)
    XCTAssertTrue(selection.selectedIDs.isEmpty)
    XCTAssertNil(selection.anchorID)
  }
}
