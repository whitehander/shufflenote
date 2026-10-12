import XCTest
@testable import ShuffleNoteMac

@MainActor
final class MacDraftAutosaveControllerTests: XCTestCase {
  func testFixedTenSecondClockCoalescesContinuousInputAndDoesNotResetOnEdits() async throws {
    let clock = VirtualDraftClock()
    let persistence = FakeDraftPersistence(note: fixtureNote())
    let controller = clock.makeController(persistence: persistence)
    let sessionID = controller.register(note: persistence.notes[0])
    controller.startClock()

    for index in 0..<100 {
      controller.update("draft-\(index)", sessionID: sessionID)
    }
    clock.advance(by: 9.999)
    XCTAssertEqual(persistence.requests.count, 0)

    clock.advance(by: 0.001)
    await controller.waitForCurrentBatchForTesting()
    XCTAssertEqual(persistence.requests.count, 1)
    XCTAssertEqual(persistence.requests[0].content, "draft-99")
    XCTAssertEqual(persistence.drainCount, 1)

    controller.update("second-period", sessionID: sessionID)
    clock.advance(by: 9.999)
    XCTAssertEqual(persistence.requests.count, 1)
    clock.advance(by: 0.001)
    await controller.waitForCurrentBatchForTesting()
    XCTAssertEqual(persistence.requests.map(\.content), ["draft-99", "second-period"])
  }

  func testAckRebasesSubmittedRevisionAndPreservesNewerDraft() async throws {
    let persistence = FakeDraftPersistence(note: fixtureNote())
    persistence.blockNextSave = true
    let controller = MacDraftAutosaveController(persistence: persistence)
    let sessionID = controller.register(note: persistence.notes[0])
    controller.update("revision-1", sessionID: sessionID)
    controller.tick()
    await waitUntil { persistence.pendingContinuation != nil }

    controller.update("revision-2", sessionID: sessionID)
    persistence.finishBlockedSave()
    await controller.waitForCurrentBatchForTesting()

    let inFlight = try XCTUnwrap(controller.sessions[sessionID])
    XCTAssertEqual(inFlight.baseContent, "revision-1")
    XCTAssertEqual(inFlight.draftContent, "revision-2")
    XCTAssertEqual(inFlight.persistedRevision, 1)
    XCTAssertTrue(inFlight.isDirty)

    try await controller.flush(sessionID: sessionID)
    let saved = try XCTUnwrap(controller.sessions[sessionID])
    XCTAssertEqual(saved.baseContent, "revision-2")
    XCTAssertEqual(saved.draftContent, "revision-2")
    XCTAssertFalse(saved.isDirty)
    XCTAssertEqual(persistence.requests.map(\.content), ["revision-1", "revision-2"])
  }

  func testFailedPersistenceClearsSubmittedInFlightRevisionForLaterFlush() async throws {
    let persistence = FakeDraftPersistence(note: fixtureNote())
    persistence.failNextSave = true
    let controller = MacDraftAutosaveController(persistence: persistence)
    let sessionID = controller.register(note: persistence.notes[0])
    controller.update("retry me", sessionID: sessionID)
    controller.tick()
    await controller.waitForCurrentBatchForTesting()

    XCTAssertNil(controller.sessions[sessionID]?.inFlightRevision)
    XCTAssertTrue(controller.sessions[sessionID]?.isDirty == true)
    try await controller.flush(sessionID: sessionID)
    XCTAssertEqual(persistence.notes[0].content, "retry me")
    XCTAssertNil(controller.sessions[sessionID]?.inFlightRevision)
  }

  func testThrownPersistenceClearsSubmittedInFlightRevisionForLaterFlush() async throws {
    let persistence = FakeDraftPersistence(note: fixtureNote())
    persistence.throwNextSave = true
    let controller = MacDraftAutosaveController(persistence: persistence)
    let sessionID = controller.register(note: persistence.notes[0])
    controller.update("retry after throw", sessionID: sessionID)
    controller.tick()
    await controller.waitForCurrentBatchForTesting()

    XCTAssertNil(controller.sessions[sessionID]?.inFlightRevision)
    XCTAssertTrue(controller.sessions[sessionID]?.isDirty == true)
    try await controller.flush(sessionID: sessionID)
    XCTAssertEqual(persistence.notes[0].content, "retry after throw")
    XCTAssertNil(controller.sessions[sessionID]?.inFlightRevision)
  }
}

@MainActor
private final class FakeDraftPersistence: MacDraftPersistence, @unchecked Sendable {
  private(set) var notes: [Note]
  private(set) var requests: [DraftSaveRequest] = []
  private(set) var drainCount = 0
  private(set) var pendingContinuation: CheckedContinuation<PersistDraftsResult, Never>?
  private var blockedRequest: DraftSaveRequest?
  var blockNextSave = false
  var failNextSave = false
  var throwNextSave = false
  private var sequence: UInt64 = 1
  private var durableVersion: UInt64 = 1

  init(note: Note) { notes = [note] }

  func load() async throws -> BackendSnapshot { snapshot() }

  func persistDrafts(_ requests: [DraftSaveRequest]) async throws -> PersistDraftsResult {
    self.requests.append(contentsOf: requests)
    if throwNextSave {
      throwNextSave = false
      throw FixturePersistenceError.failed
    }
    if failNextSave {
      failNextSave = false
      return PersistDraftsResult(
        outcomes: requests.map { _ in .failed(message: "fixture failure") },
        snapshot: snapshot()
      )
    }
    if blockNextSave, let request = requests.first {
      blockNextSave = false
      blockedRequest = request
      return await withCheckedContinuation { pendingContinuation = $0 }
    }
    return apply(requests)
  }

  func drain() async throws -> BackendSnapshot {
    drainCount += 1
    return snapshot()
  }

  func finishBlockedSave() {
    guard let pendingContinuation, let blockedRequest else { return }
    self.pendingContinuation = nil
    self.blockedRequest = nil
    pendingContinuation.resume(returning: apply([blockedRequest]))
  }

  private func apply(_ requests: [DraftSaveRequest]) -> PersistDraftsResult {
    let outcomes = requests.map { request -> DraftSaveOutcome in
      if request.kind == .provisional,
         request.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return .saved(DraftSaveAck(
          sessionID: request.sessionID,
          sessionEpoch: request.sessionEpoch,
          submittedRevision: request.submittedRevision,
          savedContent: request.content,
          durableVersion: durableVersion,
          note: nil
        ))
      }
      guard let index = notes.firstIndex(where: { $0.id == request.noteID }) else {
        return .conflict(noteID: request.noteID, latestNote: nil)
      }
      guard notes[index].content.utf8.elementsEqual(request.expectedContent.utf8) else {
        return .conflict(noteID: request.noteID, latestNote: notes[index])
      }
      notes[index].content = request.content
      notes[index].updatedAt += 1
      durableVersion += 1
      sequence += 1
      return .saved(DraftSaveAck(
        sessionID: request.sessionID,
        sessionEpoch: request.sessionEpoch,
        submittedRevision: request.submittedRevision,
        savedContent: request.content,
        durableVersion: durableVersion,
        note: notes[index]
      ))
    }
    return PersistDraftsResult(outcomes: outcomes, snapshot: snapshot())
  }

  private func snapshot() -> BackendSnapshot {
    BackendSnapshot(publicationSequence: sequence, notes: notes, deletedMarkers: [], bridgeError: nil, isReady: true)
  }
}

private enum FixturePersistenceError: Error {
  case failed
}

@MainActor
private final class VirtualDraftClock {
  private struct Scheduled {
    let deadline: TimeInterval
    let action: @MainActor () -> Void
  }

  private(set) var now: TimeInterval = 0
  private var entries: [UUID: Scheduled] = [:]

  func makeController(persistence: any MacDraftPersistence) -> MacDraftAutosaveController {
    MacDraftAutosaveController(
      persistence: persistence,
      now: { self.now },
      schedule: { delay, action in
        let id = UUID()
        self.entries[id] = Scheduled(deadline: self.now + delay, action: action)
        return { self.entries[id] = nil }
      }
    )
  }

  func advance(by delta: TimeInterval) {
    now += delta
    while let next = entries.min(by: { $0.value.deadline < $1.value.deadline }), next.value.deadline <= now {
      entries[next.key] = nil
      next.value.action()
    }
  }
}

private func fixtureNote() -> Note {
  Note(id: "fixture-note", content: "base", createdAt: 1, updatedAt: 1, likeScore: 0,
       characterCount: 4, wordCount: 1, quickInputX: nil, quickInputY: nil)
}

@MainActor
private func waitUntil(_ predicate: () -> Bool) async {
  for _ in 0..<1000 {
    if predicate() { return }
    await Task.yield()
  }
}
