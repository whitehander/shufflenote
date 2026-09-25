import Foundation

/// The user explicitly accepted enabling CloudKit sync before legacy-note
/// migration review is complete. Existing content may conflict across devices.
public enum ShuffleNoteSyncMigrationSafety {
  public static let cloudSyncApproved = true
  public static let holdMessage = "iCloud 동기화는 기존 메모 이전 안전성 검토가 끝날 때까지 일시 정지되어 있습니다. 이 기기 안의 저장과 편집은 계속 사용할 수 있습니다."
}
