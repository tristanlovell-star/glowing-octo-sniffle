# Screen time coach: notes for working on it

## Phase

**Version 1 is built and going to the family (28 December 2026).** Parent 1 chose to skip the rest of
the technical spike and build the whole of version 1 as written in
`Docs/screen-time-requirements.md`. Only tests 4 and 5 of the spike were run, on an adult's phone
(`Docs/screen-time-spike-findings.md`). Everything else is first being tried by the family's real
use, so the on-device record (below) matters: it is how timing questions get answered now.

Version 1 is for the two kids, on iPhone and iPad. Adults (requirement E7) are version 2.

## Ground rules

- Ask before adding anything the requirements don't list.
- Don't guess at Apple API behaviour. Where it isn't known, say so here under "Not yet proven".
- App names, tokens and per-app usage never leave a device. The server gets minutes per group,
  counts, activity titles from the family's own list, and what a kid types into a request.
- Evidence photos go to parents only and the server deletes them after 24 hours.
- Kids never see each other's screen time. `GET /api/screen` is adults only.
- Keep XcodeGen. Don't change SchoolTime Mimic.
- Anything under `Spotter/Server/` deploys the live family server when pushed.

## How it fits together

| Piece | Where | Job |
| --- | --- | --- |
| Rules | `Shared/ScreenEngine.swift` | Pure functions over `ScreenState`: usage step in, state and notices out. No Apple frameworks. All behaviour changes start here, with a test in `Tests/ScreenEngineTests.swift`. |
| Models | `Shared/ScreenModels.swift` | `ScreenSettings` (per kid, set by a parent), `ScreenState` (today, per device), groups, notices. |
| Shared storage | `Shared/ScreenStore.swift`, `ScreenShared.swift` | App Group defaults: settings, state, the four app selections. `ScreenStore.handle` is the one place an event becomes state + shield + notifications. |
| Notifications | `Shared/ScreenNotifier.swift` | Words for every notice. Runs in the app and in the monitor. |
| Monitor extension | `Monitor/` | Called by iOS for each usage step and bedtime. Calls `ScreenStore.handle`, nothing else. |
| Shield extensions | `Shield/`, `ShieldAction/` | Block screen text by reason, with progress. Main button leaves a note and opens Spotter (`openParentalControlsApp`, iOS 26.5+). |
| Report extension | `Report/`, `ReportShared/` | Seven-day per-app review, drawn inside Apple's sandbox. |
| App side | `App/ScreenCoach.swift` | Permission, registering what to watch, published state for the screens. |
| Sync | `App/ScreenSync.swift` | Reports totals to the server; applies settings, parent commands and the other device's minutes; reads Health; Screen smart points. Works without `AppStore` (background wake). |
| Ideas | `App/ScreenIdeas.swift` | On-device rules for the three suggestions and the reason line. |
| Screens | `App/ScreenKidViews.swift`, `ScreenSetupViews.swift`, `ScreenParentViews.swift` | Kid card and sheets; on-device setup behind the PIN; parents' view on their own phones; the iPad join and home screens. |
| Server | `Server/server.js`, "Screen time coach" section | Settings, per-device day totals, requests, commands, evidence photos, second-device link codes, silent push. |

### How time is measured

The app registers one all-day `DeviceActivity` schedule per group, each with a usage event every
5 minutes (`ScreenNames.ladder`: to 3 hours for Watch, Play and Scroll, 2 hours for Create and learn).
Each event that fires tells the monitor "this group has now reached N minutes today". That is the
only signal there is: the coach never knows what is on screen. So:

- every time in the rules is accurate to about 5 minutes, and totals read up to 5 minutes low per group;
- "still using" means "another step arrived"; "took a break" means "no step for 20 minutes";
- past 3 hours in one group nothing more is counted (the daily limit should sit below that);
- steps that arrive within 20 seconds of registering are treated as catch-up and don't prompt.

### The ladder

idle → heads-up (budget used, or 45 minutes without a break) → break prompt after the group's
finish-up time (movie mode moves it) → reminder 10 minutes later if steps keep coming → apps paused.
A pause lifts on a learning block (in the monitor, app closed), movement since the pause began
(read from Health by the app), a photo the AI check plainly matches, or a parent. Bedtime and the
daily limit only lift with a parent, or in the morning.

### Two devices

A kid's iPad joins as the same family member with a six-digit code from their iPhone
(`POST /api/link`, `POST /api/join/device`) and runs in companion mode (`AppData.screenCompanion`):
the coach only, no quests. Each device reports its own minutes; the server tells each one the
other's total (`elsewhere`), so budgets cover both. Movement seen on the iPhone lifts a pause on
the iPad through the server. Points earned on the iPad are collected by the iPhone.

## Where version 1 differs from the requirements

| Requirement | What was built instead, and why |
| --- | --- |
| A3 unsorted apps count as Play | Not possible: an app in no group is invisible to the coach. Setup tells parents to tick whole categories so new apps are covered. |
| A4 parent approves a group move from their phone | The parent can say yes from their phone, but the move is done on the kid's device: app tokens can't be sent. |
| C6 real break detection | Not available. The iOS 26.4 usage capability is left out (EU-only for customers, all-or-nothing permission). |
| D5 daylight and rain | Daylight is fixed at 6 am to 6:30 pm. No weather. |
| D8 Claude-written suggestions | Not built (optional in the requirements). |
| D9 tapping opens the learning app | Not possible with app tokens. The kid opens it themselves; the coach counts the minutes. |
| F1 a new daily quest | Screen smart is a card and bonus points (up to 6 a day) rather than an eighth quest, so "perfect day" and the 21-point quest total are unchanged. |
| I4 progress on the block screen | Shown, but movement progress only refreshes when Spotter runs (opened, or woken by Health). |
| I13 notification with the photo | The notification is text; the photo opens in Spotter. A photo in the notification needs another extension. |
| H1 budgets in setup | Setup uses age defaults; budgets are under Times and limits. |

## Not yet proven on devices

Nothing below has been seen working. Check the on-device record when the family reports something odd.

- Child authorisation (`requestAuthorization(for: .child)`) on the kids' devices, and whether the
  `authorizationConflict` seen in the spike comes back.
- Whether 36 events per schedule register, and how late 5-minute steps fire (the spike saw one
  10-minute event fire between 9m40 and 10m35).
- `includesPastActivity` catch-up after re-registering mid-day.
- Bedtime schedules per weekday, and the 5-minute warning.
- Health background delivery waking the app, and how stale Watch data is.
- Silent push reaching a kid's device, and how quickly.
- Local notifications posted from the monitor extension (only the shield action extension was tested).
- Everything on iPad, and the report extension on any device.
- Signing the release builds with Family Controls (Distribution).

## The on-device record

`ScreenLog` appends a line for every step, notice, block change, sync and push to a file in the App
Group: times, event names and counts, never app names. Grown-ups → Screen time coach → "What the
coach did, and when" shows and shares it. Ask for it before changing timing code.

## Conventions

- New fields on `ScreenSettings`, `ScreenState` or `ScreenLocal` need a default; they are read with
  `tolerant(from:defaults:)` so old saved data and old server answers still load.
- The server sanitises every setting (`screenSettings`). A new setting must be added there too or
  the server drops it.
- The monitor extension has a small memory limit. Keep `ScreenStore.handle` light: no networking,
  no images, no Health.
- Bundle IDs: `.monitor`, `.shield`, `.shieldaction`, `.report`; App Group `group.<bundle id>`.
