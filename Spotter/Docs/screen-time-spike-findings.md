# Screen time spike: findings so far (interim)

> **28 December 2026: the spike stopped here.** Parent 1 chose to skip the remaining tests and build
> version 1 in full. Tests 1, 2, 3 (read), 6, 7, 8 and 9 were never run, and nothing was tested on a
> child's device or an iPad. The lab that produced these results has been replaced by the real
> feature; what is still unproven is listed in `Spotter/ScreenTime/CLAUDE.md`.

**Status: interim.** Two of the nine questions have been tested, on one phone. This is not yet the
basis for agreeing the feature design. It records what is known, what that means for the
requirements it touches, and the shortest list of tests still needed.

## What was run

- 28 December 2026, one session, a grown-up's iPhone 17 Pro Max on iOS 27.3, individual authorisation.
- Lab build from `claude/screen-time-spike` at `95bc32e`, built with Xcode 26.6. No signing errors.
- Setup, test 4 (block screen buttons) and the first run of test 5 (learning time lifts the block).
- Evidence: the exported lab log (133 lines) and the tester's notes. The log holds times, event
  names and counts only.

Not run: tests 1, 2, 3 (the reading itself), 6, 7, 8 and 9; test 5's restart run; anything on a
child's phone or under child authorisation.

## Answers so far

### Question 4 · What can the block screen's buttons do? Answered for iOS 26.5 and later, adult phone

| Response from the button | What happened | Evidence |
|---|---|---|
| Close | The blocked app closed to the home screen. One tap. | Run a, and every "Not now" tap |
| Defer | Nothing visible. The block screen stayed. | Run b: 28 taps logged, no change |
| None | Nothing visible. The block screen stayed. | Run c: 13 taps logged, no change |
| Open the app (new in iOS 26.5) | Spotter came forward about half a second after the tap, including from fully closed. One tap. | Run d: tap 15:53:36.529, launched 15:53:36.604, at the front 15:53:37.043 |
| Close or None, plus a notification | A notification appeared within a few seconds. Tapping it opened Spotter on the suggestions placeholder. Two taps. | Runs e and f: notification posted 0.03 s and 0.007 s after the tap; placeholder shown 6.5 s and 4.7 s after the tap, which includes the time taken to tap the notification |

Three things follow:

1. **A one-tap route into Spotter exists** on iOS 26.5 and later. On its own it lands on whatever
   screen Spotter last showed (the Today tab from a cold start), because the app isn't told why it
   was opened.
2. **The button's extension can write to shared storage** before it responds: all its log lines
   arrived. So it can leave a note saying "show suggestions", which the app reads as it comes
   forward. This is the proposed route. It has **not been tested yet**; it is in the lab as a new
   route, "Open Spotter on ideas" (test 4, run g).
3. **The notification route works as a fallback** for a device on an iOS older than 26.5, at the cost
   of a second tap and a few seconds.

**The block screen can read shared storage.** Its subtitle changed to match the route picked in the
lab in every run (tester's report, 28 December). So it can show live information such as progress.

Open points: the block screen's own log lines never arrived, although the screen was drawn every
time. So it can read shared storage but its writes to the shared log file did not land. Whether it
can write anything at all is unknown; the lab now also keeps a count to find out. Runs a to c were done with Spotter still in the background, not swiped away; that
shouldn't matter for those three responses but it wasn't checked.

### Question 5 · Can learning time lift the block with Spotter closed? Yes, in one run

- 16:08:28 the test started: Fun group blocked, a 10-minute threshold set on the Create and learn group.
- 16:08:44 Spotter was swiped away. The Fun app was confirmed blocked.
- 16:19:35.452 the monitor was told the threshold had been reached, and 0.012 s later it lifted the
  block. Spotter was not launched at any point in between; its next launch is 16:23:44.
- The Fun app then opened normally without Spotter having been opened.

Timing: the threshold arrived 11 min 08 s after the test started. The learning app went on screen
somewhere between 32 and 85 seconds after the start, so the callback came roughly **9 min 40 s to
10 min 35 s** after learning began. That is within about half a minute of the 10 minutes asked for,
but the stopwatch was only good to the minute, so it says nothing finer than that.

Limits of this result: one run, an adult phone, individual authorisation, phone awake and in use
throughout, no restart in between.

### Question 3 · The iOS 26.4 usage capability: permission behaviour only

The reading itself wasn't run. What setup showed:

- With the capability in the build, the permission screen was a single request titled **Allow
  "Spotter Lab" to Access App & Website Usage?**, saying the app can see which apps are installed
  and which websites are visited, when and for how long. There was no way to grant ordinary Screen
  Time access without data access.
- The resulting status was `approvedWithDataAccess`, on an Australian phone, in a development build.
- The screen also said **"Only one app or service can access this data at a time."**
- Three of five requests failed with `authorizationConflict` ("Family Controls authorization is
  available for only one application at a time") before succeeding. Two of those were half a second
  apart, so a double tap explains them; the first one isn't explained. No other Screen Time app
  (SchoolTime Mimic included) has been run on this phone or the children's devices, so a competing
  app isn't the cause here. It still means Spotter and SchoolTime Mimic may not be able to hold
  access on the same device at once; that is untested.

What this means: including this capability changes what every user is asked to approve, into
something more alarming, in exchange for data Apple only lets customers outside development read in
the EU. Unless test 3 shows something unexpected, the feature should ship **without** this
capability, and C6 (real break detection) would have to come from stepped thresholds (question 2) or
not at all.

A knock-on effect for the spike: everything so far ran under `approvedWithDataAccess`. Thresholds and
shields should also be confirmed under plain `approved`, which needs a lab build without the
capability.

## What this means for the requirements

Only requirements touched by evidence so far are listed. Everything else is untested.

| Requirement | Reading so far |
|---|---|
| **I3** Mental evidence lifts the block automatically | **Looks feasible.** The monitor lifted the block by itself after 10 minutes of learning with Spotter closed. Needs repeating on a child's phone and after a restart. |
| **A2 / B4** Create and learn is measured separately | Consistent with I3: a threshold on one group fired while another group was blocked. |
| **E4** Step 4 blocks Watch, Play and Scroll; Create and learn stays open | The block and the open learning apps coexisted as required in the one run. |
| **D1, C5** Getting from the block screen to suggestions | **Feasible.** One tap on iOS 26.5+ if run g confirms the note-passing route; two taps via a notification otherwise. Every family device is on 27.2 or later, so the one-tap route is available on all of them. |
| **E6** "Ask for more" from the block screen | The block screen has two buttons only. With one used for ideas and one for "Not now", "Ask for more" has to live on the suggestions screen inside Spotter, or replace "Not now". A design decision, not a platform limit. |
| **I4** Progress shown on the block screen | **Looks feasible.** The block screen read a value from shared storage and showed it. How fresh that value can be depends on Health timing (test 7). |
| **C6** Real break detection | **Unlikely via the 26.4 capability** (EU-only for customers, and a heavier permission prompt). Stepped thresholds are still untested. |
| **H1** Setup includes Screen Time approval | No competing app is installed today. Whether Spotter can share a device with SchoolTime Mimic is untested and matters only if both are wanted. |

## Still needed before the full findings

In order of how much each one decides:

1. **Test 4, run g** (2 minutes): "Open Spotter on ideas". Confirms the one-tap route.
2. **Tests 5 and 4g on one child's phone** under child authorisation (about 20 minutes). Also note
   whether SchoolTime Mimic or any other Screen Time app is installed, and whether the permission
   request fails first time.
3. **Test 2** (break detection, about 20 minutes). Decides whether C6 has any route at all.
4. **Test 1** (threshold accuracy, about 26 minutes). Decides how tight budgets and grace periods can be.
5. **Test 7** (Health timing after a Watch walk). Decides how I2 and I4 can work.
6. **Test 9** (remote changes). Decides G2 and I7. Needs the held-back server update.
7. Tests 3, 6 and 8 are short and can fit around the others.

Both children's Apple Accounts are children in the Family Sharing group (confirmed 28 December 2026),
so child authorisation can be tested on their devices.

## Family devices (reported 28 December 2026)

| Who | Device | Version |
|---|---|---|
| Parent 1 | iPhone 17 Pro Max | iOS 27.3 |
| Older child | iPhone 16e | iOS 27.2.1 |
| Older child | iPad mini (6th generation) | iPadOS 27.2 |
| Younger child | iPhone 14 Pro Max | iOS 27.2.1 |
| Younger child | iPad (10th generation) | iPadOS 27.2.1 |

All are past iOS 26.5, so the notification fallback is not needed for this family. No other Screen
Time app has been run on any of them.

## Not in this document yet

The natural-break design, the full requirement-by-requirement table and the revised build order
depend on tests 1, 2, 7 and 9, and will be written when those results are in.
