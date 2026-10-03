import SwiftUI
import ShuffleNoteSyncCore

struct SettingsModalView: View {
  @ObservedObject var store: NoteStore
  @ObservedObject var preferences: AppPreferences
  @ObservedObject var cloudSyncController: CloudSyncController
  @Environment(\.dismiss) private var dismiss
  @State private var inventoryReport: MigrationInventoryScanResult?
  @State private var inventoryStatus: String?
  @State private var legacyCloudKitEnvironment: LegacyCloudKitMigrationInventorySource.Environment?
  @State private var legacyCloudKitStatus: String?
  @State private var isScanningLegacyCloudKit = false
  @State private var isEditorActionOrderPresented = false

  private var inventoryCounts: [(String, Int)] {
    guard let inventoryReport else { return [] }
    let classifications: [(MigrationInventoryClassification, String)] = [
      (.exactMatch, "일치"), (.missingFromDrive, "Drive에 없음"),
      (.missingFromLocal, "로컬에 없음"), (.conflict, "내용 충돌"),
      (.localDeletion, "로컬 삭제 표시"), (.driveDeletion, "Drive 삭제 표시")
    ]
    return classifications.map { classification, label in
      (label, inventoryReport.comparisons.filter { $0.classification == classification }.count)
    }
  }

  private func scanMigrationInventory() {
    if let driveURL = CloudDriveNoteSyncService.migrationNotesURL() {
      let result = MigrationInventoryService().scan(
        localNotes: store.cloudNoteSnapshots(),
        deletedNotes: store.deletedNoteMarkers(),
        driveNotesURL: driveURL
      )
      inventoryReport = result
      inventoryStatus = result.localInventory != nil && result.driveInventory != nil
        ? "점검 완료: 요약만 표시합니다. 노트 본문은 표시하지 않습니다."
        : "점검 미완료: 일부 자료를 읽을 수 없거나 확인이 필요합니다."
    } else {
      inventoryReport = nil
      inventoryStatus = "점검 미완료: iCloud Drive 위치를 사용할 수 없습니다."
    }

    guard let environment = legacyCloudKitEnvironment else {
      legacyCloudKitStatus = "CloudKit 환경을 선택한 뒤 다시 점검해 주세요."
      return
    }
    isScanningLegacyCloudKit = true
    legacyCloudKitStatus = "CloudKit 자료를 읽는 중…"
    Task {
      let scan = await SettingsLegacyCloudKitInventoryAdapter().scan(selectedEnvironment: environment)
      switch scan {
      case .environmentMismatch:
        legacyCloudKitStatus = SettingsLegacyCloudKitInventoryDisplay.environmentMismatch
      case .inventory(let result):
        legacyCloudKitStatus = SettingsLegacyCloudKitInventoryDisplay.summary(result, environment: environment)
      }
      isScanningLegacyCloudKit = false
    }
  }

  private func sourceCount(_ inventory: ShuffleNoteSyncMigrationInventory?, tombstones: Bool = false) -> String {
    guard let inventory else { return "확인 불가" }
    let count = tombstones
      ? inventory.items.filter(\.isTombstone).count
      : inventory.items.filter { !$0.isTombstone }.count
    return "\(count)개"
  }

  private var syncStatusText: String {
    if !ShuffleNoteSyncMigrationSafety.cloudSyncApproved {
      return ShuffleNoteSyncMigrationSafety.holdMessage
    }

    if cloudSyncController.syncing {
      return "iCloud와 동기화 중..."
    }

    if let lastError = cloudSyncController.lastError {
      return "오류: \(lastError)"
    }

    if let lastSyncedAt = cloudSyncController.lastSyncedAt {
      return "마지막 동기화 \(formatSyncTimestamp(lastSyncedAt))"
    }

    return preferences.iCloudSyncEnabled
      ? "켜짐 - 변경 후 잠시 뒤 동기화, 활성 상태에서는 15초마다 확인"
      : "꺼짐 - 눌러서 자동 동기화 켜기"
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        HStack {
          if isEditorActionOrderPresented {
            Button {
              isEditorActionOrderPresented = false
            } label: {
              Label("설정", systemImage: "chevron.left")
            }
            .buttonStyle(.plain)
          } else {
            Text("설정")
              .font(.headline.weight(.bold))
          }

          Spacer()

          Button {
            dismiss()
          } label: {
            Image(systemName: "xmark")
              .font(.system(size: 12, weight: .bold))
          }
          .buttonStyle(ToolbarIconButtonStyle())
          .help("닫기")
        }

        if isEditorActionOrderPresented {
          EditorActionOrderSettingsSection(preferences: preferences)
        } else {
          AppearanceSettingsSection(preferences: preferences)

          Divider()

          Button {
            isEditorActionOrderPresented = true
          } label: {
            HStack {
              VStack(alignment: .leading, spacing: 4) {
                Text("편집 버튼 순서")
                  .font(.subheadline.weight(.semibold))
                Text("키보드 위에 표시할 버튼과 순서를 변경합니다.")
                  .font(.caption)
                  .foregroundStyle(.secondary)
              }
              Spacer()
              Image(systemName: "chevron.right")
                .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)

          Divider()

        VStack(alignment: .leading, spacing: 10) {
          Text("전역 단축키")
            .font(.subheadline.weight(.semibold))
          HotKeySettingsRow(
            title: "메인 윈도우 보기/가리기",
            hotKey: $preferences.showMainWindowHotKey
          )
          HotKeySettingsRow(
            title: "빠른 입력 창 토글 및 포커스",
            hotKey: $preferences.toggleQuickInputHotKey
          )
        }

        Divider()

        VStack(alignment: .leading, spacing: 10) {
          Text("이전 자료 점검")
            .font(.subheadline.weight(.semibold))

          Picker("CloudKit 환경", selection: $legacyCloudKitEnvironment) {
            Text("선택 필요").tag(nil as LegacyCloudKitMigrationInventorySource.Environment?)
            Text("Development").tag(LegacyCloudKitMigrationInventorySource.Environment.development as LegacyCloudKitMigrationInventorySource.Environment?)
            Text("Production").tag(LegacyCloudKitMigrationInventorySource.Environment.production as LegacyCloudKitMigrationInventorySource.Environment?)
          }
          .pickerStyle(.segmented)
          .disabled(isScanningLegacyCloudKit)
          .accessibilityLabel("이전 CloudKit 자료 환경 선택")

          Button(action: scanMigrationInventory) {
            Label("이전 자료 점검", systemImage: "doc.text.magnifyingglass")
          }
          .accessibilityLabel("이전 자료 점검 시작")
          .accessibilityHint("로컬 노트, iCloud Drive 자료와 선택한 CloudKit 환경을 읽고 요약만 표시합니다.")
          .disabled(isScanningLegacyCloudKit)

          if let legacyCloudKitStatus {
            Text(legacyCloudKitStatus)
              .font(.caption)
              .foregroundStyle(legacyCloudKitStatus.contains("점검 완료") || legacyCloudKitStatus.contains("없습니다") ? Color.secondary : Color.orange)
              .accessibilityLabel(legacyCloudKitStatus)
          }

          if let inventoryStatus {
            Text(inventoryStatus)
              .font(.caption)
              .foregroundStyle(inventoryReport?.localInventory != nil && inventoryReport?.driveInventory != nil ? Color.secondary : Color.orange)
              .accessibilityLabel(inventoryStatus)
          }

          if let inventoryReport {
            Text("로컬 노트 \(sourceCount(inventoryReport.localInventory)) · 로컬 삭제 표시 \(sourceCount(inventoryReport.localInventory, tombstones: true)) · Drive 노트 \(sourceCount(inventoryReport.driveInventory))")
              .font(.caption)
              .accessibilityLabel("로컬 노트 \(sourceCount(inventoryReport.localInventory)), 로컬 삭제 표시 \(sourceCount(inventoryReport.localInventory, tombstones: true)), iCloud Drive 노트 \(sourceCount(inventoryReport.driveInventory))")
            ForEach(Array(inventoryCounts.enumerated()), id: \.offset) { _, entry in
              Text("\(entry.0): \(entry.1)개")
                .font(.caption)
                .accessibilityLabel("\(entry.0) \(entry.1)개")
            }
            Text("확인 필요 항목: \(inventoryReport.blockers.count)개")
              .font(.caption)
              .accessibilityLabel("확인 필요 항목 \(inventoryReport.blockers.count)개")
            if !inventoryReport.blockers.isEmpty {
              Text("일부 항목을 분류할 수 없습니다. 점검 결과가 불완전합니다.")
                .font(.caption)
                .foregroundStyle(.orange)
            }
          }
        }

        Divider()

        VStack(alignment: .leading, spacing: 12) {
          Text("iCloud 동기화")
            .font(.subheadline.weight(.semibold))

          Toggle("iCloud 동기화", isOn: $preferences.iCloudSyncEnabled)
            .toggleStyle(.switch)
            .disabled(!ShuffleNoteSyncMigrationSafety.cloudSyncApproved)

          HStack(spacing: 10) {
            Label(syncStatusText, systemImage: preferences.iCloudSyncEnabled ? "icloud.fill" : "icloud.slash")
              .font(.caption)
              .foregroundStyle(cloudSyncController.lastError == nil ? Color.secondary : Color.red)
              .lineLimit(2)

            Spacer()

            Button {
              cloudSyncController.syncNow()
            } label: {
              Label("지금 동기화", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(!ShuffleNoteSyncMigrationSafety.cloudSyncApproved || !preferences.iCloudSyncEnabled || cloudSyncController.syncing)
          }
        }

        Divider()

        VStack(alignment: .leading, spacing: 12) {
          Text("시스템")
            .font(.subheadline.weight(.semibold))

          Toggle("로그인 시 자동 실행", isOn: $preferences.launchAtLoginEnabled)
            .toggleStyle(.switch)

          Toggle("자동 실행 때 메인 윈도우 표시", isOn: $preferences.showMainWindowAtLoginLaunch)
            .toggleStyle(.switch)
            .disabled(!preferences.launchAtLoginEnabled)
        }

        Divider()

        VStack(alignment: .leading, spacing: 12) {
          Text("빠른 입력 닫기 동작")
            .font(.subheadline.weight(.semibold))

          Picker("다시 눌렀을 때", selection: $preferences.quickCloseMode) {
            ForEach(QuickCloseMode.allCases) { mode in
              Text(mode.label).tag(mode)
            }
          }
          .pickerStyle(.radioGroup)

          Text(preferences.quickCloseMode.description)
            .font(.caption)
            .foregroundStyle(.secondary)

          DelayInputRow(preferences: preferences)
        }
        }
      }
      .padding(22)
    }
    .preferredColorScheme(preferences.preferredAppearance.colorScheme)
  }
}

private struct EditorActionOrderSettingsSection: View {
  @ObservedObject var preferences: AppPreferences

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("편집 버튼 순서")
        .font(.subheadline.weight(.semibold))
      Text("오른쪽 핸들을 드래그해 버튼 순서를 바꾸세요.")
        .font(.caption)
        .foregroundStyle(.secondary)
      ForEach(Array(preferences.editorActionOrder.enumerated()), id: \.element) { index, action in
        HStack(spacing: 8) {
          Text(action.title)
            .frame(maxWidth: .infinity, alignment: .leading)
          Image(systemName: "line.3.horizontal")
            .foregroundStyle(.secondary)
            .frame(width: 36, height: 32)
            .contentShape(Rectangle())
            .draggable(action.rawValue)
            .help("드래그하여 순서 변경")
        }
        .padding(.vertical, 8)
        .dropDestination(for: String.self) { values, _ in
          guard let value = values.first, let source = EditorActionID(rawValue: value) else { return false }
          move(source, to: index)
          return true
        }
      }
    }
  }

  private func move(_ action: EditorActionID, to destination: Int) {
    var order = preferences.editorActionOrder
    guard let source = order.firstIndex(of: action), source != destination else { return }
    order.remove(at: source)
    order.insert(action, at: min(destination, order.count))
    withAnimation(.easeInOut(duration: 0.18)) {
      preferences.editorActionOrder = order
    }
  }
}

private struct AppearanceSettingsSection: View {
  @ObservedObject var preferences: AppPreferences

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("화면 모드")
        .font(.subheadline.weight(.semibold))

      HStack(spacing: 8) {
        ForEach(PreferredAppearance.allCases) { appearance in
          Button {
            preferences.preferredAppearance = appearance
          } label: {
            Text(appearance.label)
          }
          .buttonStyle(.bordered)
          .tint(preferences.preferredAppearance == appearance ? Color.accentColor : Color.secondary)
          .accessibilityLabel(appearance.label)
        }
      }

      Text("시스템 기본값을 선택하면 macOS 설정을 따릅니다.")
        .font(.caption)
        .foregroundStyle(.secondary)
    }
  }
}
