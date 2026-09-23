import Foundation
import ShuffleNoteSyncCore

enum ShuffleNoteSyncCoreBridge {
  static func runSmokeTest() throws -> [String: Any] {
    let seedText = "iPhone 초안 🌙"
    let insertionIndex = UInt64(seedText.unicodeScalars.count)
    let seed = try ShuffleNoteSyncDocument(
      actor: ShuffleNoteSyncActor("ios-smoke-seed"),
      text: seedText
    )
    let seedBytes = seed.save()

    var phone = try ShuffleNoteSyncDocument(
      actor: ShuffleNoteSyncActor("ios-smoke-phone"),
      savedBytes: seedBytes
    )
    var mac = try ShuffleNoteSyncDocument(
      actor: ShuffleNoteSyncActor("ios-smoke-mac"),
      savedBytes: seedBytes
    )

    try phone.insert(" +phone", at: insertionIndex)
    try mac.insert(" +mac", at: insertionIndex)

    var reloadedPhone = try ShuffleNoteSyncDocument(
      actor: ShuffleNoteSyncActor("ios-smoke-phone-restart"),
      savedBytes: phone.save()
    )
    let reloadedMac = try ShuffleNoteSyncDocument(
      actor: ShuffleNoteSyncActor("ios-smoke-mac-restart"),
      savedBytes: mac.save()
    )

    try reloadedPhone.merge(reloadedMac)
    let mergedText = try reloadedPhone.text
    let reloadedMerged = try ShuffleNoteSyncDocument(
      actor: ShuffleNoteSyncActor("ios-smoke-reader"),
      savedBytes: reloadedPhone.save()
    )

    return [
      "success": true,
      "text": try reloadedMerged.text,
      "containsSeed": mergedText.contains(seedText),
      "containsPhoneEdit": mergedText.contains("+phone"),
      "containsMacEdit": mergedText.contains("+mac"),
    ]
  }
}
