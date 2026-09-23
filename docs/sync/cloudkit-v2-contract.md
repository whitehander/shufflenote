# ShuffleNote CloudKit V2 Sync Contract

Status: normative design contract for P0. This document fixes the wire and durable-state behavior for the later SyncCore implementation. It does not claim that CloudKit, Apple signing, or device convergence has been tested.

## 1. Scope and invariants

- Sync only through the signed-in user's CloudKit **private database** in the existing `iCloud.com.whitehander.shufflenote` container. Do not add a service, app login, public database, or shared database.
- Keep local SQLite as the source of truth for immediate edits and durable pending work. CloudKit is a transport and remote copy, not the local write path.
- Keep the V2 namespace separate from the legacy `ShuffleNoteZone/Note` writer. V2 uses custom zone `ShuffleNoteSyncV2` and record type `SyncNoteV2`.
- Use a stable record name derived from the existing note ID. Do not mint a new document ID during sync or migration.
- A document's Automerge binary is opaque to CloudKit and travels as a `CKAsset`. Devices merge CRDT histories locally; a timestamp never chooses a content winner.
- Saves use CloudKit optimistic concurrency with `.ifServerRecordUnchanged`. A `serverRecordChanged` response is a merge/retry input, not permission to force-save with `.allKeys` or `.changedKeys`.
- A remote delete is a permanent, monotonic tombstone for that document ID. V1 never expires or physically deletes V2 tombstones.
- Every local or remote durable item is scoped to container, CloudKit environment, account, and zone. State from one scope must never be used in another.

## 2. CloudKit record schema

| Field | Type | Contract |
|---|---|---|
| `schemaVersion` | Int64 | Record envelope schema. Unknown versions are quarantined and never rewritten by an older client. |
| `payloadVersion` | Int64 | Automerge/document payload schema. Unknown versions are quarantined. |
| `isDeleted` | Int64/bool | Monotonic false→true. Once true, it cannot be reset for this record name. |
| `deletedAt` | Date, optional | Display/diagnostic time for tombstones. Not a conflict order. |
| `createdAt` | Date | Display metadata only. |
| `displayUpdatedAt` | Date | Display metadata only. Never a winner-selection clock. |
| `payloadHash` | String, optional | Hash of exact CKAsset bytes for integrity checks. May be absent for a tombstone. |
| `payloadAsset` | CKAsset, optional | Complete Automerge binary, including text and supported metadata. Required for a live document; not required for a tombstone. |
| `seedSourceHash` | String, optional | Migration source hash while/after establishing the initial shared seed. Identifies the exact canonical source content. |
| `seedHeads` | String/data, optional | Serialized Automerge heads identifying the initial shared seed in the CRDT history. Must be verifiable in the payload history. |

Record identity is `(containerIdentifier, environment, accountScope, zoneName, recordType, recordName)`. `recordName` is a deterministic encoding of the pre-existing note ID; the encoding must be reversible or retain the original ID in the local mapping. CKRecord `recordChangeTag` and serialized system fields are cached locally as opaque CAS inputs. Do not compare change-tag strings lexically or numerically.

For a new non-migration document, a create collision with no known common seed is an identity conflict. Quarantine/recover it; never merge unrelated documents merely because their record names collide. Migration seed collisions follow §7 only.

## 3. Local durable schema and transaction boundaries

SQLite remains the existing app database. SyncCore owns document writes and adds these logical tables (physical naming/column details can be refined without changing their semantics):

| Table | Durable responsibility |
|---|---|
| `sync_documents` | Scoped CRDT bytes, heads, `localGeneration`, `sentGeneration`, tombstone state, CloudKit system fields, and integrity metadata. |
| `sync_outbox` | Pending create/update/delete and the generation/snapshot selected for each attempt. ACK is tied to that generation only. |
| `sync_inbox` | Complete downloaded record/page material, scope, page identity, application state, and retry/quarantine state. |
| `sync_zone_state` | Scoped opaque zone token, account epoch, scan generation/state, and subscription/fetch status. |
| `sync_recovery` | Preserved local edits, divergent migration versions, late edits after delete, and records needing user recovery. |
| `sync_migrations` | Idempotency ledger keyed by scope + legacy note ID + source hash, plus seed status and journal replay cursor. |

Required scope key for every row: `(container, environment, accountScope, zone)`. Document identity is additionally note ID/record name. Legacy local-only data uses an explicit `local` account scope until attached through migration; it is not silently treated as whichever CloudKit account is currently available.

One local edit transaction commits all of: CRDT binary and heads, notes/UI projection, incremented `localGeneration`, and corresponding durable outbox work. The UI may render optimistically, but it may report saved only after this local commit. An upload ACK records returned CKRecord system fields and the exact attempted generation. If `localGeneration` advanced while the request was in flight, the newer generation and outbox entry remain pending.

CKAsset upload files remain stable and present until their operation finishes. Downloaded temporary assets are copied into app-owned durable storage before an inbox item can be marked complete. Hash/version validation and file durability precede inbox completion.

## 4. Send, compare-and-swap, and merge

1. Select a durable outbox snapshot for the active scope and capture its `localGeneration` and CRDT heads.
2. Create or update the deterministic `SyncNoteV2` record and save with `.ifServerRecordUnchanged`, using cached system fields when available.
3. On success, atomically persist returned system fields and ACK only the attempted generation. A later generation remains pending.
4. On `serverRecordChanged`, obtain the server record and CKAsset. Verify envelope, payload version, asset bytes, and `payloadHash` before merge.
5. For a normal record with a verified common CRDT history, merge local and remote Automerge histories, persist the result/outbox locally, then retry against the newest system fields. A merge that produces no new heads/content does not enqueue a redundant save.
6. If either side is deleted, tombstone wins. Keep any unsent local content in recovery before closing the live editing session. Never create the same ID again.
7. If this is an unresolved migration `seedPending` record, route to §7. Do not feed independent temporary seeds into ordinary CRDT merge.
8. Bound immediate conflict retries; keep durable work pending and back off after repeated conflicts. Batch independent records non-atomically with per-record results so one failure does not discard other records' ACKs. Reduce batch size after `limitExceeded`.

Retrying the same CRDT history after an uncertain save response must be idempotent: no duplicate characters, documents, or counter increments.

## 5. Receive pages, inbox, and token durability

Fetch zone changes from the last **durable** `CKServerChangeToken`. Full scans are for first sync or token-expiry recovery only.

For each CloudKit page, validate and make all records, system fields, asset bytes, and required copies durable in `sync_inbox`; in the **same SQLite transaction**, persist that page's next zone token. This is the only allowed case where a token may advance before visible projection application: restart can replay the complete inbox page. A token must never advance past data that exists only in memory or a temporary CloudKit URL.

Apply inbox records idempotently, one document at a time. The CRDT/document state, notes projection, generation/outbox consequence, and inbox applied marker commit atomically. Reapplying after a crash yields the same state. Do not mark a page fully applied until every record is applied or durably quarantined.

If any required asset download/copy or page transport step fails, do not advance that page token. Previously persisted records may be retried idempotently; the page cannot be treated as complete. Unknown schema/version or malformed payload is preserved byte-for-byte in durable quarantine and surfaced as a document error; never upload the quarantined bytes back as a repair. Continue independent records where possible.

Follow `moreComing` until drained. Notifications are hints to fetch, not the change data. Missing/coalesced pushes are recovered by token-based fetch while active and on activation/resume.

### Crash boundary fixture meaning

`fixtures/sync/token-inbox-crash-boundary.json` models the permitted boundary: page inbox bytes and token commit together, then process death occurs before projection. After restart, inbox replay applies the record once and leaves the token unchanged. A fixture or implementation state in which token is committed but page material is absent is invalid and must be rejected.

## 6. Delete and account/environment isolation

Normal deletion updates the same record with `isDeleted=true` under CAS; it does not physically delete the record. Keep tombstones indefinitely in V1. A client that observes a tombstone cancels pending saves for that ID, retains unsent edits in `sync_recovery`, closes the editor session, and cannot reactivate the record. If a physical deletion event is unexpectedly received, record a local deletion/recovery state and do not recreate automatically.

On each operation, scope must match the current container, environment, account scope, and zone. Resolve account with CloudKit account status/user identity and account-change notifications. A transient account lookup failure is not a new account; pause cloud work and keep local edits. On A→B, cancel/invalidate A operations via `accountEpoch`, preserve A's local data/outbox/token/system fields, and start with B's distinct scope. Returning B→A may resume only A's scope. Development and Production are distinct scopes even under the same Apple ID. Never migrate data between environments implicitly.

Private database use does not imply end-to-end encryption equivalence to another app. Do not claim that. This contract uses the existing container and user's private database only.

## 7. Migration and `seedPending` race journal

Migration begins from a consistent local/Drive/legacy-CloudKit inventory and backup. Legacy sources are read-only during inventory. Keep only one active writer per data scope; disable the old Drive writer before V2 migration. Record source hashes and deletion markers without logging document bodies. A missing file alone is not evidence of deletion.

For each existing note ID, the first V2 creator proposes one canonical initial CRDT seed. It writes `seedSourceHash` and `seedHeads` with the payload. Until that exact seed is confirmed by CloudKit, local edits are stored as an ordered, durable `seedPending` journal separate from the temporary seed. Never mix those edits into the unconfirmed seed.

On CAS create loss:

1. Fetch and verify the winning record, asset, `seedSourceHash`, and `seedHeads`.
2. If source hashes and canonical source content match, discard the loser's independent temporary CRDT seed from merge consideration. Create the local actor branch from the winner's `seedHeads`, replay only the loser's journal in sequence against that base, then merge that branch with the winner's latest CRDT state. Do not apply stale text offsets directly to the winner's latest text.
3. Persist journal replay cursor and seed-finalized state atomically with the resulting local CRDT/outbox. Replaying after a crash cannot duplicate an edit.
4. If source hashes/content differ, or the common seed cannot be verified, preserve the loser source plus journal result as a deterministic recovery version keyed by scope + legacy ID + source hash. Do not choose using `updatedAt` and do not merge independent seeds.
5. If the winner is a tombstone, accept deletion and place the local journal result in recovery.

Migration ledger key is `(scope, legacyNoteID, sourceHash)`, making retries and interrupted migration idempotent. After seed finalization, queued new input is applied to the established CRDT and regular outbox. A completed migration means more than a successful CloudKit write; eventual other-device receipt must be separately evidenced. Keep legacy files/records until reviewed rollback and convergence evidence permit cleanup.

Fixtures in `fixtures/sync/` define deterministic protocol examples, not Automerge binary encodings. `baseHeads`/`seedHeads` and operation anchors stand for concrete heads/anchors that the implementation tests must bind to library output.

## 8. Error and recovery behavior

| Condition | Required behavior |
|---|---|
| `changeTokenExpired` | Preserve local docs/outbox; isolate the expired token; start a durable, resumable full-scan generation. Do not infer deletion from absence until the scan completes. |
| Existing previously synced ID absent after full scan | Quarantine/recovery; neither auto-delete local data nor recreate remotely. Distinguish never-uploaded local creates. |
| `zoneNotFound` / `userDeletedZone` | If this was an established zone, preserve local data and show recovery required. Do not auto-upload everything. |
| `unknownItem` during update | Re-read/resolve deletion and zone state; do not silently turn update into create. |
| `quotaExceeded` | Continue local writes, preserve outbox, report iCloud capacity issue; do not spin retries. |
| Offline/transient CloudKit/account errors | Keep local commits/outbox; use bounded exponential backoff with jitter and honor `retryAfterSeconds`. |
| Unsupported version / invalid asset / hash mismatch | Preserve exact remote material in quarantine, expose document error, do not overwrite or re-upload it. |
| Disk full/corruption | Keep source/queue material and surface failure. Do not ACK token/page/application. |
| Cancellation or stale callback | Validate scope, `accountEpoch`, and generation before applying callback. |

## 9. Fixture contract and expected outcomes

Each JSON fixture is a synthetic protocol vector. `expected` describes the unique durable state after all listed actions, including exact document body when relevant, pending/recovery work, and token state. Implementations may add fields, but must preserve these outcomes. Fixtures intentionally do not assert CloudKit latency, signing, push delivery, or device behavior.
