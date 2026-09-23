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
      actor: ShuffleNoteSyncActor("ios-smoke-phone"),
      savedBytes: phone.save()
    )
    var reloadedMac = try ShuffleNoteSyncDocument(
      actor: ShuffleNoteSyncActor("ios-smoke-mac"),
      savedBytes: mac.save()
    )

    try reloadedPhone.merge(reloadedMac)
    try reloadedMac.merge(reloadedPhone)
    let mergedText = try reloadedPhone.text
    let reloadedMerged = try ShuffleNoteSyncDocument(
      actor: ShuffleNoteSyncActor("ios-smoke-reader"),
      savedBytes: reloadedPhone.save()
    )
    let didConverge = try mergedText == reloadedMac.text && mergedText == reloadedMerged.text
    let containsSeed = mergedText.contains(seedText)
    let containsPhoneEdit = mergedText.contains("+phone")
    let containsMacEdit = mergedText.contains("+mac")

    guard didConverge && containsSeed && containsPhoneEdit && containsMacEdit else {
      throw NSError(
        domain: "ShuffleNoteSyncCoreBridge",
        code: 1,
        userInfo: [NSLocalizedDescriptionKey: "Automerge save/reload/symmetric-merge smoke test did not converge"]
      )
    }

    return [
      "success": true,
      "text": try reloadedMerged.text,
      "didConverge": didConverge,
      "containsSeed": containsSeed,
      "containsPhoneEdit": containsPhoneEdit,
      "containsMacEdit": containsMacEdit,
    ]
  }
}
