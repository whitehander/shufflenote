# P1 controlled iOS editor feasibility reassessment

Date: 2026-09-24

## Decision

P1 remains **not passed**. No production change was made. A component-only
selection patch or a narrow adapter around the existing controlled React Native
`TextInput` cannot preserve a Korean marked composition and the user's local
undo/redo history after a remote text update.

## Physical failure evidence

Scenario: the isolated Release bundle
`com.whitehander.shufflenote.p1editorprobe` rendered the real
`MarkdownWysiwygEditor`; a synthetic remote JS controlled-value append added
`[REMOTE-P1]` after local keyboard input. The test bundle did not open the
standard app, user notes database, iCloud, or CloudKit.

Artifact: `p1-physical-editor-native-observer-undo-redo.json`
(`sha256 936280127c3ce4151178f4ed0a4c4355f1bbc24232a28339eff380eacff0ffcc`).

The native `RCTUITextView` observer contains 1,200 samples. The pre-update
state `기준 gks문장` with selection `6–6` and `canUndo=true` appears 70 times.
After the controlled remote append, `기준 gks문장 [REMOTE-P1]` with selection
`18–18`, `canUndo=false`, and `canRedo=false` appears 264 times. The remote
marker appears in 1,124 samples. This proves the current controlled-value
route retained the text but moved the caret to the end and discarded the native
undo stack.

The same physical run observed no non-null `markedRange`. iPhone Mirroring
used the Mac's external keyboard and committed Korean input immediately, so it
does not prove marked-composition handling or a successful undo/redo cycle.

## Static route proof

Invocation:

```sh
rg -n -C 3 "MarkdownWysiwygEditor|onChangeText=|handleChangeText|EditorTextChange" src/features/writing src/components
rg -n -C 3 "setTextAndSelection|markedTextRange" node_modules/react-native/Libraries node_modules/react-native/React/Fabric
```

`MarkdownWysiwygEditor` receives only `value: string` and reports an anonymous
full replacement through `onChangeText`. `WritingEditorSurface` forwards that
value unchanged, and `useWritingDraft.handleChangeText` ignores the optional
`EditorTextChange` and immediately persists the complete string. There is no
remote origin, session/base revision, composition state, selection anchor, or
local operation history on that path.

React Native 0.83.6 exposes only `focus`, `blur`, and
`setTextAndSelection` for iOS `TextInput`. Its Fabric component replaces the
backing attributed text whenever the string differs. React Native itself
documents the Korean/marked-text condition as a text-comparison fallback; it
does not expose an undo-safe remote patch API. Sending a whole remote string
through that command is therefore the same class of update observed in the
physical failure, and it can terminate composition.

## Smallest valid redesign

P4 must introduce an open-document editor session which:

1. labels local input and remote merge application separately and stores the
   base heads/revision for each local edit;
2. exposes native marked-text state, keeps remote durable apply separate, and
   defers only the visible remote patch until composition ends;
3. maps selection through CRDT anchors after the merged display text is ready;
4. represents undo/redo as inverse operations from that session, rather than
   replaying a historical full string into `TextInput`.

Only after that contract exists can a small iOS `UITextView` adapter be tested
against the real Korean software keyboard. Applying a local-only workaround in
`MarkdownWysiwygEditor` would have no way to distinguish a local echo from a
remote change and would not meet the undo/IME contract.

## Verification

```sh
npm run test:writing
npm run typecheck
```

Both commands passed on 2026-09-24. The focused writing suite compiled and ran
22 checks successfully; `tsc --noEmit` exited successfully. These checks cover
the existing edit-range conversion and draft behavior only. They do not prove
the missing real software-keyboard composition or local-only undo/redo gate.

## Cleanup check

The test source, native observer hook, derived harness artifacts, and isolated
test bundle were removed before this reassessment. No `/Applications/ShuffleNote.app`
replacement or standard-app installation occurred in this task.
