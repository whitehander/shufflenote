import Foundation
import Security

/// Connects the explicit Settings selection to the environment selected by the
/// app's signed CloudKit entitlement. CloudKit itself follows that entitlement.
struct SettingsLegacyCloudKitInventoryAdapter {
  enum ScanResult {
    case environmentMismatch
    case inventory(LegacyCloudKitMigrationInventoryResult)
  }

  private let signedEnvironment: LegacyCloudKitMigrationInventorySource.Environment?
  private let client: any LegacyCloudKitInventoryClient

  init(
    signedEnvironment: LegacyCloudKitMigrationInventorySource.Environment? = Self.currentSignedEnvironment(),
    client: any LegacyCloudKitInventoryClient = CloudKitLegacyInventoryClient()
  ) {
    self.signedEnvironment = signedEnvironment
    self.client = client
  }

  func scan(
    selectedEnvironment: LegacyCloudKitMigrationInventorySource.Environment
  ) async -> ScanResult {
    guard signedEnvironment == selectedEnvironment else { return .environmentMismatch }
    let source = LegacyCloudKitMigrationInventorySource(environment: selectedEnvironment, client: client)
    return .inventory(await source.scan())
  }

  private static func currentSignedEnvironment() -> LegacyCloudKitMigrationInventorySource.Environment? {
    var code: SecStaticCode?
    guard SecStaticCodeCreateWithPath(
      Bundle.main.bundleURL as CFURL,
      SecCSFlags(rawValue: 0),
      &code
    ) == errSecSuccess,
    let code else { return nil }

    var signingInformation: CFDictionary?
    guard SecCodeCopySigningInformation(
      code,
      SecCSFlags(rawValue: kSecCSSigningInformation),
      &signingInformation
    ) == errSecSuccess,
    let signingInformation,
    let entitlements = (signingInformation as NSDictionary)[kSecCodeInfoEntitlementsDict as String] as? [String: Any],
    let environment = entitlements["com.apple.developer.icloud-container-environment"] as? String
    else { return nil }

    switch environment {
    case "Development": return .development
    case "Production": return .production
    default: return nil
    }
  }
}

enum SettingsLegacyCloudKitInventoryDisplay {
  static func summary(
    _ result: LegacyCloudKitMigrationInventoryResult,
    environment: LegacyCloudKitMigrationInventorySource.Environment
  ) -> String {
    let label = environment == .development ? "Development" : "Production"
    switch result.outcome {
    case .available:
      return "\(label) 환경 점검 완료: \(result.recordCount)개 자료 · 삭제 표시 \(result.tombstoneCount)개 · 확인 필요 항목 \(result.blockers.count)개"
    case .absent:
      return "\(label) 환경: 이전 CloudKit 자료 영역이 없습니다."
    case .unavailable(let reason):
      switch reason {
      case .environmentNotConfigured:
        return "CloudKit 환경을 선택한 뒤 다시 점검해 주세요."
      case .accountUnavailable:
        return "\(label) 환경: iCloud 계정을 사용할 수 없어 점검하지 못했습니다."
      case .permissionDenied:
        return "\(label) 환경: 읽기 권한이 없어 점검하지 못했습니다."
      case .invalidAccountScope, .readFailed:
        return "\(label) 환경: 자료를 모두 확인하지 못해 점검 결과가 불완전합니다."
      }
    }
  }

  static let environmentMismatch = "선택한 CloudKit 환경과 앱 서명 환경이 달라 점검하지 않았습니다."
}
