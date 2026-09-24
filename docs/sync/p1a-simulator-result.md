# P1a editor-session Simulator result

- Date: 2026-09-25
- Result: **PASS** for the deterministic iOS Simulator composition gate.
- Simulator: iPhone 17 Pro Max, `1F60BDB3-5479-4729-972C-E378F6AE842B`.
- Test: `P1aCompositionDiagnostics/testDeterministicMarkedCompositionDefersRemoteAndPreservesUndo`.
- Result bundle: `.omo/evidence/p1a-diagnose-simulator-run35.xcresult`.
- Test log: `.omo/evidence/p1a-diagnose-simulator-run35.log` (`TEST EXECUTE SUCCEEDED`).
- Accessibility evidence: `.omo/evidence/p1a-run35-attachments/`.

## Verified sequence

The harness inserted Korean `가` as marked text while a remote append was pending. The pending state remained deferred until composition commit. After commit, the text was `가기준 문장 [REMOTE-P1A]`. Undo produced `기준 문장 [REMOTE-P1A]`; Redo restored `가기준 문장 [REMOTE-P1A]`. This verifies the local insertion can be undone/redone while retaining the independently merged remote append.

## Run32–34 diagnosis

The earlier trace had two contributing issues. The diagnostic commit hook posted the text-change notification, which synchronously committed the local insertion and merged the remote append, but then immediately reconciled the still-stale `UITextView` projection. That recorded an extra deletion of the remote suffix. Removing that redundant reconciliation fixed the operation ordering. Run34 then showed the remote append survived the hook, but the original assertions only established the remaining Undo/Redo behavior. Run35 added actual post-Undo and post-Redo text assertions and passed.

Run32's diagnostic note incorrectly described the local text as not merged based on the final accessibility payload; its trace contained a transient merge, and its final payload was captured after the broken Undo/Redo sequence. The corrected final interpretation is recorded in `.omo/evidence/p1a-diagnostic-trace-run32.md`.

## Limits

This is a deterministic `UITextView` marked-text test on iOS Simulator. The Simulator's Korean software keyboard did not expose a reliable live marked range in the separate keyboard-driven probe. No claim is made about physical iPhone keyboard behavior, background delivery, or CloudKit end-to-end convergence. All future iOS verification uses Simulator only per the user's direction.
