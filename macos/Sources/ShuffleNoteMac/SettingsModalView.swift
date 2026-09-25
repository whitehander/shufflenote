import SwiftUI
import ShuffleNoteSyncCore

struct SettingsModalView: View {
  @ObservedObject var preferences: AppPreferences
  @ObservedObject var cloudSyncController: CloudSyncController
  @Environment(\.dismiss) private var dismiss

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
    VStack(alignment: .leading, spacing: 20) {
      HStack {
        Text("설정")
          .font(.headline.weight(.bold))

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

      AppearanceSettingsSection(preferences: preferences)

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
    .padding(22)
    .preferredColorScheme(preferences.preferredAppearance.colorScheme)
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
