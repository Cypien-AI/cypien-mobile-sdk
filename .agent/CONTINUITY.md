# Continuity

## Snapshot
- 2026-08-10T19:49:37+07:00 [USER] Review the iOS calculation engine.
- 2026-08-10T19:50:29+07:00 [CODE] Found session leakage, disconnected event/cart triggers, unreachable bounce paths, transient segment override, and shared-state races.
- 2026-08-10T20:06:16+07:00 [USER] Priority narrowed to popups, sessions, custom events, and iOS fixes.
- 2026-08-10T20:06:16+07:00 [CODE] Popup triggers now reevaluate on time, scroll, touch, and custom events; delivery queues and deduplicates per session.
- 2026-08-10T20:06:16+07:00 [CODE] Session rollover resets calculation/tracker state and preserves the visible screen as the new session entry.
- 2026-08-10T20:06:16+07:00 [CODE] Custom events synchronously feed event/cart state, use the current session, and expose correct GA4 calculation keys.
- 2026-08-10T20:14:57+07:00 [USER] Requested additional popup, session, custom-event, queue, and concurrency tests.
- 2026-08-10T20:14:57+07:00 [CODE] Added regression coverage for display limits, timed/scroll/inactivity/rage triggers, overlay queueing, cart/SKU rules, rollover payload IDs, concurrent state access, and expired-session resets.
- 2026-08-10T20:22:39+07:00 [USER] Requested thermo-nuclear code-quality review of the current worktree.
- 2026-08-10T20:22:39+07:00 [CODE] Review verdict is request changes: non-atomic session/screen transitions, pre-init popup binding loss, processor-queue callback deadlock, duplicated trigger evaluation, singleton coupling, and configuration-dependent tests.
- 2026-08-10T20:43:19+07:00 [USER] Requested every thermo-nuclear review finding be fixed.
- 2026-08-10T20:43:19+07:00 [CODE] Session/screen transitions are atomic; processor logging no longer calls external observers on its isolation queue; live settings and lifecycle orchestration are injected.
- 2026-08-10T20:43:19+07:00 [CODE] Popup binding retries after SDK initialization; trigger evaluation is canonical and timers run only for clock-based conditions; cart SKU state is deduplicated.
- 2026-08-10T20:43:19+07:00 [CODE] DEBUG-only probes were removed and deep-link/interest coverage now exercises canonical behavior with isolated storage.
- 2026-08-10T20:47:24+07:00 [USER] Asked to fix the remaining Xcode supported-platform metadata warning.
- 2026-08-10T20:47:24+07:00 [TOOL] Confirmed the warning is emitted by Xcode 26.6 for the implicit pure-SwiftPM scheme before build resolution; manifest platform metadata is valid and repo changes do not remove it.
- 2026-08-10T21:51:13+07:00 [USER] Requested removal of GA4-related tracking.
- 2026-08-10T21:51:13+07:00 [ASSUMPTION] SUPERSEDED: initial scope was iOS only.
- 2026-08-10T21:51:13+07:00 [CODE] Removed iOS Firebase/GA4 discovery, configuration, forwarding, modes, session counters, pod metadata, and iOS-facing docs; backend analytics and calculation events remain.
- 2026-08-10T22:00:23+07:00 [USER] Clarified GA4 removal must be repo-wide.
- 2026-08-10T22:00:23+07:00 [CODE] Removed Android Firebase forwarding/dependency, server Measurement Protocol forwarding/env, GA4 config/session state, wrapper taxonomy, docs, and demo simulation.
- 2026-08-10T22:00:23+07:00 [CODE] Standard backend analytics/calculation events remain under generic `CypienEventType`; repo sources contain no GA4/Firebase references.
- 2026-08-10T22:14:43+07:00 [USER] Requested an Android build using Android Studio's Java, then an Android project upgrade.
- 2026-08-10T22:14:43+07:00 [CODE] Upgraded Android to API 37, AGP 9.1.1, Gradle 9.3.1, built-in Kotlin, and Robolectric 4.16.1; fixed API 21 compatibility paths exposed by lint.

## Done
- 2026-08-10T20:14:57+07:00 [CODE] Fixed prioritized iOS popup/session/event/calculation paths and added focused regression coverage.
- 2026-08-10T20:43:19+07:00 [CODE] Fixed all nine thermo-nuclear review findings without pushing any source file past 1k lines.
- 2026-08-10T20:43:19+07:00 [TOOL] Final Debug and Release-testable suites each passed 33 tests; iOS Simulator build and `git diff --check` passed.
- 2026-08-10T20:47:24+07:00 [CODE] Reverted ineffective manifest experiments; avoided adding a duplicate Xcode project solely to suppress an upstream informational warning.
- 2026-08-10T21:51:13+07:00 [CODE] iOS event emission is backend-only; GA4 bridge and related configuration/state were deleted.
- 2026-08-10T21:51:13+07:00 [TOOL] Mac Catalyst tests and generic iOS Simulator build passed after GA4 removal.
- 2026-08-10T22:00:23+07:00 [CODE] Repo-wide event emission is backend-only; Android/iOS bridges and server forwarding were deleted.

## Working set
- `ios/{Sources,Tests,CypienSDK.podspec}`
- `android/{build.gradle,src/main}`
- `server/{src/routes/events.ts,.env.example}`
- `react-native/{src,ios,android}`
- `flutter/{lib,ios,android}`
- `test/index.html`
- `README.md`
- `.agent/CONTINUITY.md`

## Receipts
- 2026-08-10T20:47:24+07:00 [TOOL] SUPERSEDED: the supported-platform line is an Xcode 26.6 resolver warning, not an SDK build diagnostic.
- 2026-08-10T20:06:16+07:00 [TOOL] Existing user changes `.gitignore` and `AGENTS.md` were preserved.
- 2026-08-10T20:14:57+07:00 [TOOL] `PriorityFlowTests` now contains 12 focused priority tests; complete suite contains 19.
- 2026-08-10T20:22:39+07:00 [TOOL] Release-testable compilation exposed 17 references to DEBUG-only test helpers.
- 2026-08-10T20:43:19+07:00 [TOOL] Debug Mac Catalyst XCTest => 33 passed, 0 failed, 0 skipped.
- 2026-08-10T20:43:19+07:00 [TOOL] Release Mac Catalyst XCTest with `ENABLE_TESTABILITY=YES` => 33 passed, 0 failed, 0 skipped.
- 2026-08-10T20:43:19+07:00 [TOOL] Generic iOS Simulator build => exit 0; only diagnostic is existing supported-platform scheme metadata.
- 2026-08-10T20:43:19+07:00 [TOOL] `git diff --check` => exit 0; user `.gitignore` and `AGENTS.md` changes remain untouched.
- 2026-08-10T20:47:24+07:00 [TOOL] `swift package dump-package` exports `ios 13.0` correctly.
- 2026-08-10T20:47:24+07:00 [TOOL] `xcodebuild -list` reproduces the warning without invoking any build or destination.
- 2026-08-10T20:47:24+07:00 [TOOL] Explicit `.macCatalyst(.v13)` and automatic library linkage did not change the warning; both experiments were reverted.
- 2026-08-10T21:51:13+07:00 [TOOL] Mac Catalyst `xcodebuild ... test` => exit 0; generic iOS Simulator build => exit 0.
- 2026-08-10T21:51:13+07:00 [TOOL] `rg` confirms no iOS Firebase runtime/config references remain; `git diff --check` => exit 0.
- 2026-08-10T22:00:23+07:00 [TOOL] Repo-wide `rg` excluding continuity finds no GA4/Firebase references; `git diff --check` => exit 0.
- 2026-08-10T22:00:23+07:00 [TOOL] Server `npm run build`, podspec Ruby syntax, demo JavaScript syntax, and Mac Catalyst tests pass.
- 2026-08-10T22:00:23+07:00 [TOOL] Android `./gradlew test` blocked before compilation because no Java runtime is installed.
- 2026-08-10T22:00:23+07:00 [TOOL] React Native typecheck is blocked by six pre-existing Promise-cast errors in `src/index.ts`; Flutter/Dart tools are unavailable.
- 2026-08-10T22:02:10+07:00 [CODE] Removed the stale README table-of-contents link to the deleted Analytics Account section; repo-wide GA4/Firebase search remains clean.
- 2026-08-10T22:14:43+07:00 [TOOL] Android Studio OpenJDK 25 + `./gradlew test` => 23 passed; `assembleRelease` produced `android/build/outputs/aar/cypien-sdk-android-release.aar`.
- 2026-08-10T22:14:43+07:00 [TOOL] Android `lint` passed with 0 errors and one scoped AGP-current-version warning; `git diff --check` passed.
