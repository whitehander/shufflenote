import Foundation

enum OrganizerSelection {
  static func noteForDisplay(selectedNoteID: String?, filteredNotes: [Note]) -> Note? {
    if let selectedNoteID, let note = filteredNotes.first(where: { $0.id == selectedNoteID }) {
      return note
    }
    return filteredNotes.first
  }

  static func noteForDraftPersistence(selectedNoteID: String?, notes: [Note]) -> Note? {
    guard let selectedNoteID else {
      return nil
    }
    return notes.first(where: { $0.id == selectedNoteID })
  }
}
