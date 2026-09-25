# P6 account and signing progress

Date: 2026-09-25

## Completed locally

- Added iOS `fetch` and `remote-notification` background modes to the Expo app config and checked the built Release Simulator app's `Info.plist` contains both entries.
- Replaced the iOS remote-notification registration stub with a main-actor call to `UIApplication.shared.registerForRemoteNotifications()`.
- Added the iOS app-delegate subscriber hook that emits the existing `onRemoteChange` hint when a remote notification arrives. The app's JS listener requests reconciliation; foreground activation and active polling remain the correctness fallback. The notification handler reports `.noData`, because it does not wait for a full CloudKit fetch to finish in the background.
- Corrected the macOS settings copy to match its current 15-second active-state fallback interval.
- Verified the locally installed Mac app's signed entitlements contain team `52S49Y5M5W`, container `iCloud.com.whitehander.shufflenote`, CloudKit environment `Development`, and services `CloudKit` and `CloudDocuments`.
- Rebuilt the Mac app locally, replaced only `/Applications/ShuffleNote.app`, verified the signature and matching executable SHA-256 `f0dbaae0708d6d9acba9afce25bc4c8f38d8dfe45db556a292e774d43d43ae9c`, and relaunched PID `2393`.
- After app replacement, a read-only inventory of the sandboxed user database still found 39 notes, 40 SyncCore documents, and 44 pending outbox generations. No note bodies were read or changed.

## Verification

- `npm run typecheck`: passed.
- `npm run test:icloud-drive`: passed, including the new background-mode config assertion.
- Release iOS Simulator build, install, and launch: passed. The built app plist showed `fetch` and `remote-notification`.
- `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer bash macos/scripts/build-app.sh`: passed.
- Mac app signature verification, installed/built executable hash comparison, and relaunch: passed.

## Still required

This is progress, not completion of P6. Simulator build/launch does not prove APNs registration or delivery, iCloud account availability, private database access, iOS provisioning, Production schema, or account-switch isolation. The notification event is a hint and does not prove background reconciliation completed. The iOS simulator remains the only iOS test surface; no iPhone was connected or used. P8 real CloudKit and Mac-to-Simulator convergence is still unverified.
