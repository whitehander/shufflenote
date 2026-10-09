import Foundation

enum NoteListSelectionIntent: Equatable {
  case replace
  case toggle
  case range
  case addRange
}

struct NoteListSelection: Equatable {
  var selectedIDs: Set<String> = []
  var anchorID: String?

  mutating func selectOnly(_ id: String) {
    selectedIDs = [id]
    anchorID = id
  }

  mutating func reconcile(visibleIDs: [String]) {
    let visibleSet = Set(visibleIDs)
    selectedIDs.formIntersection(visibleSet)

    if let anchorID, !visibleSet.contains(anchorID) {
      self.anchorID = nil
    }
  }

  mutating func apply(
    id: String,
    intent: NoteListSelectionIntent,
    visibleIDs: [String]
  ) -> String? {
    guard visibleIDs.contains(id) else {
      return nil
    }

    reconcile(visibleIDs: visibleIDs)

    switch intent {
    case .replace:
      selectOnly(id)
      return id

    case .toggle:
      if selectedIDs.contains(id) {
        selectedIDs.remove(id)
        anchorID = id
        return nil
      }
      selectedIDs.insert(id)
      anchorID = id
      return id

    case .range, .addRange:
      guard let anchorID,
            let anchorIndex = visibleIDs.firstIndex(of: anchorID),
            let targetIndex = visibleIDs.firstIndex(of: id)
      else {
        if intent == .addRange {
          selectedIDs.insert(id)
          anchorID = id
          return id
        }
        selectOnly(id)
        return id
      }

      let range = min(anchorIndex, targetIndex)...max(anchorIndex, targetIndex)
      let rangeIDs = Set(visibleIDs[range])
      if intent == .addRange {
        selectedIDs.formUnion(rangeIDs)
      } else {
        selectedIDs = rangeIDs
      }
      return id
    }
  }

  mutating func reconcileAfterDeletion(
    deletedID: String,
    remainingStoreIDs: Set<String>,
    visibleIDs: [String],
    replacementID: String?
  ) -> Bool {
    guard !remainingStoreIDs.contains(deletedID) else {
      return false
    }

    reconcile(visibleIDs: visibleIDs)

    if selectedIDs.isEmpty,
       let replacementID,
       visibleIDs.contains(replacementID) {
      selectOnly(replacementID)
    }

    return true
  }

  @discardableResult
  mutating func reconcileAfterDeletions(
    expectedDeletedIDs: Set<String>,
    remainingStoreIDs: Set<String>,
    visibleIDs: [String],
    replacementID: String?
  ) -> Set<String> {
    let deletedIDs = expectedDeletedIDs.subtracting(remainingStoreIDs)
    selectedIDs.subtract(deletedIDs)
    reconcile(visibleIDs: visibleIDs)

    if selectedIDs.isEmpty,
       let replacementID,
       visibleIDs.contains(replacementID) {
      selectOnly(replacementID)
    }

    return deletedIDs
  }
}
