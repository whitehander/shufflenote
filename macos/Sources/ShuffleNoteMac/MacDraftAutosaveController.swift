import Foundation

@MainActor
final class MacDraftAutosaveController {
  static let interval: TimeInterval = 10

  private(set) var sessions: [DraftSessionID: DraftSessionState] = [:]
  private let persistence: any MacDraftPersistence
  private let onSnapshot: @MainActor (BackendSnapshot) -> Void
  var didCompleteTick: (@MainActor () -> Void)?
#if DEBUG
  var didMeasureDrainForTesting: (@MainActor (TimeInterval) -> Void)?
  var didMeasureBatchForTesting: (@MainActor (TimeInterval) -> Void)?
#endif
  private let now: () -> TimeInterval
  private let schedule: (TimeInterval, @escaping @MainActor () -> Void) -> () -> Void
  private var cancellation: (() -> Void)?
  private var nextTick: TimeInterval?
  private var batchInFlight = false
  private var persistenceTask: Task<Void, Error>?
  private var persistenceTaskID: UUID?
  private var pendingTick = false
  private var hasObservedSnapshot = false
  private var lastSnapshotSequence: UInt64 = 0

  init(
    persistence: any MacDraftPersistence,
    onSnapshot: @escaping @MainActor (BackendSnapshot) -> Void = { _ in },
    now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
    schedule: @escaping (TimeInterval, @escaping @MainActor () -> Void) -> () -> Void = { delay, action in
      let item = DispatchWorkItem { Task { @MainActor in action() } }
      DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
      return { item.cancel() }
    }
  ) {
    self.persistence = persistence
    self.onSnapshot = onSnapshot
    self.now = now
    self.schedule = schedule
  }

  func register(note: Note?, provisionalID: String? = nil) -> DraftSessionID {
    let id = UUID()
    let noteID = note?.id ?? provisionalID ?? UUID().uuidString
    let content = note?.content ?? ""
    sessions[id] = DraftSessionState(
      sessionID: id,
      sessionEpoch: 1,
      noteID: noteID,
      kind: note == nil ? .provisional : .existing,
      baseContent: content,
      draftContent: content,
      revision: 0,
      persistedRevision: 0,
      lastDurableVersion: 0,
      conflict: .none,
      inFlightRevision: nil,
      position: nil,
      deleteIfEmpty: false
    )
    return id
  }

  func unregister(_ id: DraftSessionID) { sessions.removeValue(forKey: id) }

  func updatePosition(_ position: WindowPosition, sessionID: DraftSessionID) {
    sessions[sessionID]?.position = position
  }

  func setDeleteIfEmpty(_ shouldDelete: Bool, sessionID: DraftSessionID) {
    sessions[sessionID]?.deleteIfEmpty = shouldDelete
  }

  func update(_ content: String, sessionID: DraftSessionID) {
    guard var session = sessions[sessionID] else { return }
    guard !session.draftContent.utf8.elementsEqual(content.utf8) else { return }
    session.draftContent = content
    session.revision &+= 1
    session.conflict = .none
    sessions[sessionID] = session
  }

  func startClock() {
    guard nextTick == nil else { return }
    nextTick = now() + Self.interval
    scheduleNextTick()
  }

  private func scheduleNextTick() {
    guard let nextTick else { return }
    cancellation?()
    cancellation = schedule(max(0, nextTick - now())) { [weak self] in
      guard let self else { return }
      var deadline = (self.nextTick ?? self.now()) + Self.interval
      while deadline <= self.now() { deadline += Self.interval }
      self.nextTick = deadline
      self.cancellation = nil
      self.tick()
      self.scheduleNextTick()
    }
  }

  func tick() {
    guard !batchInFlight, persistenceTask == nil else { pendingTick = true; return }
    let requests = sessions.values.filter(\.isDirty).sorted { $0.sessionID.uuidString < $1.sessionID.uuidString }.compactMap(request(for:))
    guard !requests.isEmpty else {
      didCompleteTick?()
      return
    }
    submit(requests)
  }

  func flush(sessionID: DraftSessionID? = nil) async throws {
    while true {
      if let running = persistenceTask, let runningID = persistenceTaskID {
        do {
          try await running.value
          clearPersistenceTask(runningID)
        } catch {
          clearPersistenceTask(runningID)
          throw error
        }
        continue
      }

      let requests = sessions.values
        .filter { $0.isDirty && (sessionID == nil || $0.sessionID == sessionID) }
        .sorted { $0.sessionID.uuidString < $1.sessionID.uuidString }
        .compactMap(request(for:))
      guard !requests.isEmpty else { return }
      let (taskID, task) = startPersistence(requests)
      do {
        try await task.value
        clearPersistenceTask(taskID)
      } catch {
        clearPersistenceTask(taskID)
        throw error
      }
    }
  }

  private func request(for session: DraftSessionState) -> DraftSaveRequest? {
    guard session.inFlightRevision == nil else { return nil }
    return DraftSaveRequest(
      sessionID: session.sessionID,
      sessionEpoch: session.sessionEpoch,
      noteID: session.noteID,
      kind: session.kind,
      submittedRevision: session.revision,
      expectedContent: session.baseContent,
      content: session.draftContent,
      createdAt: Int64(Date().timeIntervalSince1970 * 1000),
      position: session.position,
      deleteIfEmpty: session.deleteIfEmpty
    )
  }

  private var batchTask: Task<Void, Never>?

  private func startPersistence(_ requests: [DraftSaveRequest]) -> (UUID, Task<Void, Error>) {
    precondition(persistenceTask == nil, "Only one persistence batch may be submitted at a time")
    markInFlight(requests)
    let id = UUID()
    let task = Task { @MainActor [weak self] in
      guard let self else { throw CancellationError() }
      defer { self.clearInFlight(requests) }
      try await self.persist(requests)
    }
    persistenceTaskID = id
    persistenceTask = task
    return (id, task)
  }

  private func clearPersistenceTask(_ id: UUID) {
    guard persistenceTaskID == id else { return }
    persistenceTaskID = nil
    persistenceTask = nil
  }

  private func markInFlight(_ requests: [DraftSaveRequest]) {
    for request in requests where sessions[request.sessionID]?.sessionEpoch == request.sessionEpoch {
      sessions[request.sessionID]?.inFlightRevision = request.submittedRevision
    }
  }

  private func clearInFlight(_ requests: [DraftSaveRequest]) {
    for request in requests {
      guard var session = sessions[request.sessionID],
            session.sessionEpoch == request.sessionEpoch,
            session.inFlightRevision == request.submittedRevision else { continue }
      session.inFlightRevision = nil
      sessions[request.sessionID] = session
    }
  }

  private func submit(_ requests: [DraftSaveRequest]) {
    let (taskID, persistence) = startPersistence(requests)
    batchInFlight = true
    batchTask = Task { @MainActor [weak self] in
      guard let self else { return }
#if DEBUG
      let batchStart = ProcessInfo.processInfo.systemUptime
#endif
      defer {
#if DEBUG
        self.didMeasureBatchForTesting?(ProcessInfo.processInfo.systemUptime - batchStart)
#endif
        self.clearInFlight(requests)
        self.clearPersistenceTask(taskID)
        self.batchInFlight = false
        self.batchTask = nil
        self.completePendingTickIfNeeded()
      }
      do {
        try await persistence.value
      } catch {
        // One session can fail while another session in this batch committed.
        // Drain every committed local pending edit independently of conflicts.
      }
      do {
        let drainStart = ProcessInfo.processInfo.systemUptime
        let snapshot = try await self.persistence.drain()
#if DEBUG
        self.didMeasureDrainForTesting?(ProcessInfo.processInfo.systemUptime - drainStart)
#endif
        self.onSnapshot(snapshot)
        self.didCompleteTick?()
      } catch { }
    }
  }

  private func completePendingTickIfNeeded() {
    guard pendingTick, !batchInFlight else { return }
    pendingTick = false
    tick()
  }

  private func persist(_ requests: [DraftSaveRequest]) async throws {
    let result = try await persistence.persistDrafts(requests)
    var failure: DraftAutosaveError?
    for (request, outcome) in zip(requests, result.outcomes) {
      guard var session = sessions[request.sessionID], session.sessionEpoch == request.sessionEpoch else { continue }
      switch outcome {
      case .saved(let ack):
        guard ack.sessionID == request.sessionID,
              ack.sessionEpoch == request.sessionEpoch,
              ack.durableVersion > session.lastDurableVersion else { continue }
        session.lastDurableVersion = ack.durableVersion
        session.baseContent = ack.savedContent
        session.persistedRevision = max(session.persistedRevision, ack.submittedRevision)
        session.inFlightRevision = nil
        if session.kind == .provisional, ack.note != nil { session.kind = .existing }
        sessions[request.sessionID] = session
      case .conflict(_, let latest):
        session.conflict = latest == nil ? .deleted : .changed
        session.inFlightRevision = nil
        sessions[request.sessionID] = session
        failure = failure ?? .conflict(latest == nil ? "다른 편집창에서 메모가 삭제되었습니다." : "다른 편집창에서 내용이 변경되었습니다.")
      case .failed(let message):
        session.inFlightRevision = nil
        sessions[request.sessionID] = session
        failure = failure ?? .persistenceFailed(message)
      }
    }
    for (id, var session) in sessions {
      if let revision = session.inFlightRevision,
         requests.contains(where: { $0.sessionID == id && $0.submittedRevision == revision }) {
        session.inFlightRevision = nil
        sessions[id] = session
      }
    }
    apply(result.snapshot)
    if let failure { throw failure }
  }

  private func apply(_ snapshot: BackendSnapshot) {
    reconcile(snapshot)
    onSnapshot(snapshot)
  }

  func observeExternalSnapshot(_ snapshot: BackendSnapshot) {
    reconcile(snapshot)
  }

  func waitForCurrentBatchForTesting() async {
    await batchTask?.value
  }

  private func reconcile(_ snapshot: BackendSnapshot) {
    guard !hasObservedSnapshot || snapshot.publicationSequence > lastSnapshotSequence else { return }
    hasObservedSnapshot = true
    lastSnapshotSequence = snapshot.publicationSequence
    for (id, var session) in sessions {
      guard let latest = snapshot.notes.first(where: { $0.id == session.noteID }) else {
        if session.kind == .existing || snapshot.deletedMarkers.contains(where: { $0.id == session.noteID }) {
          session.conflict = session.isDirty ? .deleted : .none
        }
        sessions[id] = session
        continue
      }
      if session.isDirty {
        if !latest.content.utf8.elementsEqual(session.baseContent.utf8) {
          session.conflict = .changed
        }
      } else {
        session.baseContent = latest.content
        session.draftContent = latest.content
        session.conflict = .none
      }
      sessions[id] = session
    }
  }
}
