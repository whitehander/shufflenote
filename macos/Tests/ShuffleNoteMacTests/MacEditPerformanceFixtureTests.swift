import Foundation
import XCTest
import ShuffleNoteSyncCore
@testable import ShuffleNoteMac

/// Exercises the real autosave scheduler and persistence worker using only a temporary database.
@MainActor
final class MacEditPerformanceFixtureTests: XCTestCase {
  func testInputCallbackAndTimerWorkerDrainResponsiveness() async throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("ShuffleNoteEditPerf-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let databaseURL = directory.appendingPathComponent("notes.db")
    let store = NoteStore(databaseURL: databaseURL)
    try await store.ensureReady()
    let scope = ShuffleNoteSyncScope.local(
      container: ShuffleNoteSyncCloudKitContract.containerIdentifier,
      zone: ShuffleNoteSyncCloudKitContract.zoneName
    )
    let fixtureNotes = try await store.makePerformanceFixtureForTesting(
      noteCount: 500,
      historyEdits: 1_000,
      scope: scope
    )
    let timer = AcceleratedMainQueueTimer()
    let timedController = store.makePerformanceAutosaveControllerForTesting(
      now: { timer.uptime },
      schedule: { timer.schedule(delay: $0, action: $1) }
    )
    let heartbeat = MainQueueHeartbeat(interval: .milliseconds(10))
    defer {
      timer.stop()
      timedController.didCompleteTick = nil
      timedController.didMeasureDrainForTesting = nil
      timedController.didMeasureBatchForTesting = nil
      heartbeat.stop()
    }

    // Input callbacks only update the in-memory draft. Use a note other than the history note so
    // these samples cannot alter the 1,000-edit Automerge fixture.
    let inputSession = timedController.register(note: try XCTUnwrap(fixtureNotes.first))
    var inputSamples: [(Int, [Double])] = []
    for length in [10_000, 100_000] {
      let base = String(repeating: "a", count: length)
      var samples: [Double] = []
      for index in 0..<40 {
        let suffix: Character = index.isMultiple(of: 2) ? "x" : "y"
        let next = String(base.dropLast()) + String(suffix)
        let start = DispatchTime.now().uptimeNanoseconds
        timedController.update(next, sessionID: inputSession)
        samples.append(milliseconds(since: start))
      }
      inputSamples.append((length, samples))
    }
    timedController.unregister(inputSession)

    let historyNote = try XCTUnwrap(fixtureNotes.last)
    let timedSession = timedController.register(note: historyNote)
    var workerBatchSamples: [Double] = []
    var backgroundDrainSamples: [Double] = []
    var completedBatches = 0
    let workerBatchesCompleted = expectation(description: "30 timer-triggered worker batches complete")

    // Advance the draft before the following scheduled timer so each measured worker batch
    // performs a real save and drain.
    timedController.didCompleteTick = {
      guard completedBatches < 30 else { return }
      completedBatches += 1
      if completedBatches < 30 {
        timedController.update(self.historyBody(for: completedBatches), sessionID: timedSession)
      } else {
        workerBatchesCompleted.fulfill()
      }
    }
    timedController.didMeasureDrainForTesting = { elapsedSeconds in
      backgroundDrainSamples.append(elapsedSeconds * 1_000)
    }
    timedController.didMeasureBatchForTesting = { elapsedSeconds in
      workerBatchSamples.append(elapsedSeconds * 1_000)
    }

    timedController.update(historyBody(for: 0), sessionID: timedSession)
    heartbeat.start()
    timedController.startClock()
    await fulfillment(of: [workerBatchesCompleted], timeout: 120)
    timer.stop()
    timedController.didCompleteTick = nil
    heartbeat.stop()

    for (size, samples) in inputSamples {
      let p95 = percentile95(samples)
      let maximum = samples.max() ?? 0
      print("PERF fixture=500-notes operation=input-callback body=\(size)B count=\(samples.count) p95_ms=\(p95) max_ms=\(maximum)")
      XCTAssertLessThanOrEqual(p95, 16, "Input callback p95 exceeded the responsiveness target for \(size)B")
    }

    let heartbeatMaximum = heartbeat.delaysMilliseconds.max() ?? 0
    let workerP95 = percentile95(workerBatchSamples)
    let workerMaximum = workerBatchSamples.max() ?? 0
    let drainP95 = percentile95(backgroundDrainSamples)
    let drainMaximum = backgroundDrainSamples.max() ?? 0
    print("PERF fixture=500-notes operation=main-queue-heartbeat interval_ms=10 count=\(heartbeat.delaysMilliseconds.count) max_delay_ms=\(heartbeatMaximum) gate_ms=100")
    print("PERF fixture=500-notes operation=timer-worker-batch body=500B history=1000-edits count=\(workerBatchSamples.count) p95_ms=\(workerP95) max_ms=\(workerMaximum) timer_fires=\(timer.fireCount)")
    print("PERF fixture=500-notes operation=background-drain body=500B history=1000-edits count=\(backgroundDrainSamples.count) p95_ms=\(drainP95) max_ms=\(drainMaximum)")
    print("PERF profiler=Time-Profiler target=test-process pid=\(ProcessInfo.processInfo.processIdentifier) main-thread-stack=not-captured-by-test requires-profiler-verification database=temporary")

    XCTAssertEqual(completedBatches, 30, "Expected 30 actual timer callbacks to complete worker batches")
    XCTAssertEqual(workerBatchSamples.count, 30)
    XCTAssertEqual(backgroundDrainSamples.count, 30)
    XCTAssertGreaterThanOrEqual(timer.fireCount, 30, "Expected at least 30 actual main-queue timer callbacks")
    XCTAssertGreaterThanOrEqual(heartbeat.delaysMilliseconds.count, 30, "Expected at least 30 real main-queue heartbeat samples during the worker batches")
    XCTAssertLessThanOrEqual(heartbeatMaximum, 100, "The main queue heartbeat stalled beyond 100ms during real worker batches")
  }

  private func historyBody(for index: Int) -> String {
    var body = Array(repeating: Character("h"), count: 500)
    body[250] = index.isMultiple(of: 2) ? "M" : "N"
    return String(body)
  }

  private func milliseconds(since start: UInt64) -> Double {
    Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
  }

  private func percentile95(_ values: [Double]) -> Double {
    guard !values.isEmpty else { return 0 }
    let sorted = values.sorted()
    return sorted[min(sorted.count - 1, Int(ceil(Double(sorted.count) * 0.95)) - 1)]
  }
}

@MainActor
private final class MainQueueHeartbeat {
  private let interval: DispatchTimeInterval
  private var task: Task<Void, Never>?
  private(set) var delaysMilliseconds: [Double] = []

  init(interval: DispatchTimeInterval) { self.interval = interval }

  func start() {
    guard task == nil else { return }
    let intervalNanoseconds: UInt64
    switch interval {
    case .milliseconds(let value): intervalNanoseconds = UInt64(value) * 1_000_000
    default: intervalNanoseconds = 10_000_000
    }
    task = Task { @MainActor [weak self] in
      var expected = DispatchTime.now().uptimeNanoseconds + intervalNanoseconds
      while !Task.isCancelled {
        try? await Task.sleep(nanoseconds: intervalNanoseconds)
        guard let self, !Task.isCancelled else { return }
        let actual = DispatchTime.now().uptimeNanoseconds
        self.delaysMilliseconds.append(Double(actual > expected ? actual - expected : 0) / 1_000_000)
        expected = actual + intervalNanoseconds
      }
    }
  }

  func stop() { task?.cancel(); task = nil }
}

@MainActor
private final class AcceleratedMainQueueTimer {
  private(set) var uptime: TimeInterval = 0
  private(set) var fireCount = 0
  private var stopped = false

  func schedule(delay: TimeInterval, action: @escaping @MainActor () -> Void) -> () -> Void {
    let item = DispatchWorkItem { [weak self] in
      Task { @MainActor [weak self] in
        guard let self, !self.stopped else { return }
        // Advance the controller's clock by its full 10-second deadline while the actual
        // main-queue timer callback still fires after a short real interval.
        self.uptime += delay
        self.fireCount += 1
        action()
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: item)
    return { item.cancel() }
  }

  func stop() { stopped = true }
}
