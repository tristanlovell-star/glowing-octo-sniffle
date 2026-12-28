# Screen time coach: notes for Claude

## Current phase

**Technical spike.** The feature itself is not being built yet. The lab exists to answer nine
questions about Apple's Screen Time tools on the family's real devices. Order of work:

1. Requirements saved (`../Docs/screen-time-requirements.md`). Done.
2. Apple developer setup (`APPLE-SETUP.md`). Done; the distribution entitlement is awaiting Apple.
3. Lab built and test scripts written (`TESTS.md`). Done.
4. The family runs the tests and sends the exported logs. **Partly done: waiting for more.**
   First session 28 Dec 2026 (tests 4 and 5, one adult phone). Interim results and the remaining
   tests, in priority order, are in `../Docs/screen-time-spike-findings.md`.
5. Write `../Docs/screen-time-spike-findings.md`: an answer per question with evidence, feasibility
   per requirement (A1, C1, I4 …), a proposed natural-break design, and a revised build order.
6. Do not start the feature build until the findings have been read and the changes agreed.

## Ground rules

- Ask before adding anything the requirements don't list.
- Don't guess at Apple API behaviour. If the documentation is unclear, say so and make it a test.
- Never log or send app names, tokens or usage detail off the device. The log holds times, event
  names and counts only. App names may be shown on screen, never written down.
- The lab must not change Spotter for anyone. It is compiled out of TestFlight and family-install builds.
- Don't change SchoolTime Mimic. It lives on the default branch
  (`claude/bus-arrival-ios-watchos-widgets-01on94`; there is no `main`) and is the pattern source.
- The repo is public: no family names, server address, keys or device IDs in files or commits.
- Small commits with plain-English messages. No pull request unless asked.

## Architecture

`Spotter/project.yml` has a second app target, **SpotterLab**: the same sources and bundle ID as
`Spotter`, plus `ScreenTime/`, the compile flag `SCREEN_TIME_LAB`, its own Info.plist and
entitlements, and four embedded extensions. The `Spotter` target, its scheme and the TestFlight and
Install workflows don't reference any of it. `spotter-build.yml` compiles the `SpotterLab` scheme
for the simulator, unsigned, to catch compile errors; there is no Swift compiler in the cloud session.

| Folder | Target | Bundle ID suffix | Does |
|---|---|---|---|
| `Shared/` | all five | | App Group store, log file, lab shield store |
| `ReportShared/` | app + report | | The report's context name |
| `Lab/` | SpotterLab | (none) | Lab screen, experiments, Health probe, app hooks |
| `Monitor/` | SpotterLabMonitor | `.monitor` | Logs threshold callbacks; lifts the shield for the learning test |
| `Shield/` | SpotterLabShield | `.shield` | Draws the lab block screen |
| `ShieldAction/` | SpotterLabShieldAction | `.shieldaction` | Handles block screen buttons, tries each route |
| `Report/` | SpotterLabReport | `.report` | Seven-day per-app view inside Apple's sandbox |

App Group: `group.<bundle id>`, read from each target's `AppGroupIdentifier` Info.plist key.

Hooks in existing app code, all inside `#if SCREEN_TIME_LAB`: `App/AppDelegate.swift` (launch,
silent push, notification tap), `App/SpotterApp.swift` (suggestions placeholder),
`Core/ServerConfig.swift` (server address typed into the lab), `Core/Family.swift` (sandbox flag on
the push address, `labPush`), `UI/SettingsView.swift` and `UI/KidViews.swift` (the entry rows).

## Conventions

- Extensions stay tiny. The monitor has very little memory: one log line, one defaults read or
  write, one shield change. No networking, no decoding of large data.
- Log with `LabLog.add(source, message)`. Sources in use: `app`, `monitor`, `shield`,
  `shieldAction`, `report`, `health`, `push`, `mark`.
- Newer APIs are gated with `#available`: `includesPastActivity` (17.4), direct usage reading
  (26.4), `openParentalControlsApp` (26.5).
- SpotterLab's Info.plist block in `project.yml` repeats the Spotter target's. Keep them in step.

## Server

`server-lab-push.patch` holds a tested change to `../Server/server.js` (sandbox push addresses and
`POST /api/lab/push`). It is not applied, because any change under `Server/` deploys the family
server on push. Apply it (`git apply Spotter/ScreenTime/server-lab-push.patch`), delete the patch
file and push when the family is ready to run test 9, and say so first.

## Facts from Apple's documentation (read 23 Dec 2026)

- Direct usage reading (`DeviceActivityData.activityData(filteredBy:using:)`, iOS 26.4) needs the
  `approvedWithDataAccess` status and the app-and-website-usage entitlement. Developers can test
  anywhere; customer installs only work in the EU with an EU Apple Account.
- `ShieldActionResponse` has `close`, `defer`, `none` and, from iOS 26.5, `openParentalControlsApp`.
- The report extension's sandbox "prevents your extension from making network requests or moving
  sensitive content outside the extension's address space".
- HealthKit: the store is encrypted while the phone is locked, so background reads may fail; step
  count background delivery is at most hourly on iOS.
- Not documented on the pages read: monitor memory limit, limits on events or activities, minimum
  schedule length, whether direct usage reading works under child authorisation.
- Observed 28 Dec 2026 (iOS 27.3): with the app-and-website-usage entitlement in the build, the
  permission prompt is a single all-or-nothing "App & Website Usage" request and says only one app
  can hold it at a time. Plan to ship without that entitlement unless test 3 changes the picture.
- Family devices are all on iOS/iPadOS 27.2 or later (table in the findings), so 26.5-only APIs
  can be relied on without a fallback. The block screen extension can read shared storage (seen),
  but its log-file writes didn't arrive.
- Apple's Family Controls (Distribution) request turned out to be one team-level form, not one per
  bundle ID. Whether approval then covers all five IDs is to be confirmed when Apple replies.
