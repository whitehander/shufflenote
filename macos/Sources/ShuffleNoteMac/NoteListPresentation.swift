import Foundation

enum NoteListPresentation {
  static func noteCountText(_ count: Int) -> String {
    count == 1 ? "1 note" : "\(count) notes"
  }

  static func sortSummaryText(_ sortKey: NoteSortKey) -> String {
    "Sort: \(sortKey.label)"
  }
}
