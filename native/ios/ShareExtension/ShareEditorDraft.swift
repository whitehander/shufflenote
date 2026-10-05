import Foundation

struct ShareEditorDraft {
  let text: String
  let selection: NSRange

  static func make(from input: LoadedShareInput) -> ShareEditorDraft {
    guard input.sourceKind == "url" else {
      return ShareEditorDraft(text: input.content, selection: NSRange(location: input.content.utf16.count, length: 0))
    }

    var url = input.content
    while let last = url.unicodeScalars.last, last.value == 10 || last.value == 13 {
      url.unicodeScalars.removeLast()
    }
    let title = input.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let prefix = title.isEmpty ? "" : title + "\n"
    let text = prefix + url + "\n\n"
    return ShareEditorDraft(text: text, selection: NSRange(location: text.utf16.count, length: 0))
  }
}
