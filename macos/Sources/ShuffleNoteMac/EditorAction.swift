import Foundation

enum EditorActionID: String, CaseIterable, Identifiable, Hashable {
  case copy, cut, delete, share, plusOne, minusOne, find, undo, redo

  static let defaultOrder: [EditorActionID] = allCases
  var id: String { rawValue }

  var title: String {
    switch self {
    case .copy: return "Copy"
    case .cut: return "Cut"
    case .delete: return "Delete"
    case .share: return "Share"
    case .plusOne: return "+1"
    case .minusOne: return "-1"
    case .find: return "Find"
    case .undo: return "Undo"
    case .redo: return "Redo"
    }
  }

  var accessibilityLabel: String {
    switch self {
    case .copy: return "본문 전체 복사"
    case .cut: return "본문 전체 잘라내기"
    case .delete: return "본문 전체 지우기"
    case .share: return "본문 전체 공유"
    case .plusOne: return "좋아요 점수 1 올리기"
    case .minusOne: return "좋아요 점수 1 내리기"
    case .find: return "본문에서 찾기"
    case .undo: return "실행 취소"
    case .redo: return "다시 실행"
    }
  }

  static func normalize(_ raw: [String]?) -> [EditorActionID] {
    var result: [EditorActionID] = []
    for value in raw ?? [] {
      guard let action = EditorActionID(rawValue: value), !result.contains(action) else { continue }
      result.append(action)
    }
    for action in defaultOrder where !result.contains(action) { result.append(action) }
    return result
  }

  static func reorder(_ order: [EditorActionID], index: Int, offset: Int) -> [EditorActionID] {
    var next = normalize(order.map(\.rawValue))
    let destination = index + offset
    guard next.indices.contains(index), next.indices.contains(destination) else { return next }
    next.swapAt(index, destination)
    return next
  }
}
