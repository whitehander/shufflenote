import Foundation
import XCTest
import ShuffleNoteSyncCore
@testable import ShuffleNoteMac

/// Temp-database timing fixture. This lives only in the test target and is never copied into the app.
@MainActor
final class MacEditPerformanceFixtureTests: XCTestCase {
  func testEditAndDrainTimingsWithFiveHundredNoteFixture() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("ShuffleNoteEditPerf-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let store = NoteStore(databaseURL: directory.appendingPathComponent("notes.db"))
    var fixtureNotes: [Note] = []
    for index in 0..<500 {
      guard let note = store.addNote(content: "fixture-\(index)") else {
        XCTFail("Could not create temporary fixture note")
        return
      }
      fixtureNotes.append(note)
    }

    let inputSamples = try [10_000, 100_000].map { length -> (Int, [Double]) in
      let target = try XCTUnwrap(fixtureNotes.first)
      let base = String(repeating: "a", count: length)
      let latest = try XCTUnwrap(store.fetchNote(id: target.id))
      XCTAssertTrue(store.updateNote(id: target.id, content: base, expectedContent: latest.content))
      try store.flushPendingSyncEdits()

      var samples: [Double] = []
      var previous = base
      for index in 0..<40 {
        let next = base + (index.isMultiple(of: 2) ? "x" : "y")
        let start = DispatchTime.now().uptimeNanoseconds
        XCTAssertTrue(store.updateNote(id: target.id, content: next, expectedContent: previous))
        samples.append(milliseconds(since: start))
        previous = next
      }
      return (length, samples)
    }

    let repository = try XCTUnwrap(store.syncRepositoryForCoordinator)
    let historyNote = try XCTUnwrap(fixtureNotes.last)
    let scope = ShuffleNoteSyncScope.local(
      container: ShuffleNoteSyncCloudKitContract.containerIdentifier,
      zone: ShuffleNoteSyncCloudKitContract.zoneName
    )
    var historyText = String(repeating: "h", count: 500)
    for index in 0..<1_000 {
      let replacement = index.isMultiple(of: 2) ? "X" : "Y"
      let lower = historyText.index(historyText.startIndex, offsetBy: 250)
      let upper = historyText.index(after: lower)
      historyText.replaceSubrange(lower..<upper, with: replacement)
      _ = try repository.editDocument(scope: scope, id: historyNote.id, text: historyText, context: "perf-history")
    }

    var fullReplaceSamples: [Double] = []
    var fullReplacePrevious = historyText
    for index in 0..<30 {
      let replacement = index.isMultiple(of: 2) ? "P" : "Q"
      let lower = fullReplacePrevious.index(fullReplacePrevious.startIndex, offsetBy: 250)
      let upper = fullReplacePrevious.index(after: lower)
      var next = fullReplacePrevious
      next.replaceSubrange(lower..<upper, with: replacement)
      let start = DispatchTime.now().uptimeNanoseconds
      _ = try repository.editDocument(scope: scope, id: historyNote.id, text: next, context: "perf-full-replace")
      fullReplaceSamples.append(milliseconds(since: start))
      fullReplacePrevious = next
    }

    let initial = try XCTUnwrap(store.fetchNote(id: historyNote.id))
    XCTAssertTrue(store.updateNote(id: initial.id, content: fullReplacePrevious, expectedContent: initial.content))
    try store.flushPendingSyncEdits()

    var drainSamples: [Double] = []
    var drainPrevious = fullReplacePrevious
    for index in 0..<30 {
      let replacement = index.isMultiple(of: 2) ? "M" : "N"
      let lower = drainPrevious.index(drainPrevious.startIndex, offsetBy: 250)
      let upper = drainPrevious.index(after: lower)
      var next = drainPrevious
      next.replaceSubrange(lower..<upper, with: replacement)
      let latest = try XCTUnwrap(store.fetchNote(id: historyNote.id))
      XCTAssertTrue(store.updateNote(id: latest.id, content: next, expectedContent: latest.content))
      let start = DispatchTime.now().uptimeNanoseconds
      try store.flushPendingSyncEdits()
      drainSamples.append(milliseconds(since: start))
      drainPrevious = next
    }

    for (size, samples) in inputSamples {
      let p95 = percentile95(samples)
      let maximum = samples.max() ?? 0
      print("PERF fixture=500-notes operation=updateNote body=\(size)B count=\(samples.count) p95_ms=\(p95) max_ms=\(maximum)")
      XCTAssertLessThanOrEqual(p95, 16, "Input save p95 exceeded the responsiveness target for \(size)B")
    }
    let drainP95 = percentile95(drainSamples)
    let drainMaximum = drainSamples.max() ?? 0
    print("PERF fixture=500-notes operation=SyncCore-full-replace body=500B history=1000-edits count=\(fullReplaceSamples.count) p95_ms=\(percentile95(fullReplaceSamples)) max_ms=\(fullReplaceSamples.max() ?? 0)")
    print("PERF fixture=500-notes operation=drain body=500B history=1000-edits count=\(drainSamples.count) p95_ms=\(drainP95) max_ms=\(drainMaximum)")
    XCTAssertLessThanOrEqual(drainMaximum, 100, "A drain exceeded 100ms on the main actor")
  }

  private func milliseconds(since start: UInt64) -> Double {
    Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
  }

  private func percentile95(_ values: [Double]) -> Double {
    let sorted = values.sorted()
    return sorted[min(sorted.count - 1, Int(ceil(Double(sorted.count) * 0.95)) - 1)]
  }
}
