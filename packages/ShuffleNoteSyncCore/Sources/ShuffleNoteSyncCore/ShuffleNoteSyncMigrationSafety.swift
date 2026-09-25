import Foundation

/// Release gate for cross-device CloudKit work while legacy-note migration is
/// still being implemented and reviewed. Keep this false until the migration
/// dry run, recovery review, and explicit user approval are complete.
public enum ShuffleNoteSyncMigrationSafety {
  public static let cloudSyncApproved = false
  public static let holdMessage = "iCloud 동기화는 기존 메모 이전 안전성 검토가 끝날 때까지 일시 정지되어 있습니다. 이 기기 안의 저장과 편집은 계속 사용할 수 있습니다."
}
