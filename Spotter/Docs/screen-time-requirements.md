# Family screen time coach: functional requirements (draft v0.1)

> Saved from the family's draft with first names replaced by roles (older child, younger child, Parent 1, Parent 2). Nothing else is changed. Note that the repo has no branch called `main`: where this says `main` it means the default branch.

Dec 23, 2026 · Parent 1

## Problem and goals

The whole family spends too much time on screens, and Apple’s Screen Time limits don’t fix it. They cut in at an arbitrary moment, so they get ignored or switched off, and they treat a drawing app the same as a video feed.

The app replaces the blunt limit with a coach that picks its moment and offers something better to do.

- **Interrupt at a natural break, not mid-way.** Nobody is stopped in the middle of a show or movie; the prompt waits for the end.
- **Leave productive use alone.** Learning apps, writing, drawing, music and similar never trigger a prompt and don’t count toward the limit.
- **Suggest, don’t just stop.** At a break, the app offers a few specific things to do instead, chosen for the person and the time of day. The break is from passive use, not from the device: a reading or mental-maths game counts as a good alternative. Nothing energetic late at night.
- **Make the better choice rewarding.** For the older child and the younger child, taking a break feeds the quests, points and pocket money that Spotter’s kids mode already runs.
- **Cover everyone.** It works for the two adults as well as the two children, with different firmness for each.

Success means the limits stay switched on because nobody feels the need to override them, and total passive screen time falls week on week.

## Scope for version 1

Version 1 is for the older child and the younger child, on their iPhones and on iPads, built into Spotter, with the full four-step ladder. Parent 1 confirmed these on 23 Dec 2026.

- **People.** The older child and the younger child first. Parent 1 and Parent 2 follow in version 2, on their iPhones, using the gentler adult rules in E7.
- **Devices.** The kids’ iPhones and the iPads. Spotter becomes a universal app so it runs on iPad.
- **Firmness.** Heads-up, break prompt, reminder, then a block that lifts only when a break activity has been done and measured, plus bedtime and daily-ceiling backstops.
- **Home.** An update to Spotter, as a separable module.
- **Apple approval.** Family Controls distribution has not been requested yet. It is the first job, because nothing installs on the kids’ devices without it.

## What already exists

Most of the reward, family and parent-control plumbing is already built, across two apps in the `glowing-octo-sniffle` repo. Nothing yet tracks or shapes screen time.

| Existing piece | Where | What it gives this project |
| --- | --- | --- |
| Spotter kids mode | `Spotter/Core/Kids.swift`, `UI/Kid*.swift` on branch `claude/personalized-gym-workout-app-sf8iif` (TestFlight build 13, family install build 7, 19 Dec 2026). Not yet on `main`. | Daily quests (active minutes, steps, plates, rainbow, water, sleep, play outside, all-rounder bonus), up to 21 points a day, streaks, levels, badges, stickers, pocket money ($10 per 100 points, $15 weekly cap). |
| Spotter family features | `Spotter/Core/Family.swift`, `UI/FamilyView.swift` | Parents see each child’s quests, points and pocket money, send cheers, and set a challenge for bonus points. Push notifications are in place. |
| Spotter family server | `Spotter/Server/server.js` on fly.io | Family code sign-in, daily progress per person, challenges, cheers, the AI relay with per-person spend limits, and the install page for children’s phones (under-13s can’t use TestFlight). |
| Health data | `Spotter/Core/HealthKitManager.swift` | Steps, active minutes and sleep per person, already read on each phone. These tell the coach what a person still has left to do today. |
| SchoolTime Mimic | `SchoolTimeMimic/` on `main` | Working Screen Time code: Family Controls authorisation for a child, the app picker, a Device Activity monitor extension, a custom shield screen, and a parent area behind a PIN. |

Two gaps matter. Spotter is iPhone-only today, so it doesn’t run on an iPad. And SchoolTime Mimic’s README notes that Family Controls needs Apple’s distribution approval for each bundle ID before TestFlight or the family install route will work.

## What Apple’s Screen Time API allows

The app can be told when a chosen group of apps has been used for a set time, and it can block apps, but it cannot see what is on screen. That shapes the whole design: “the end of the episode” has to be inferred or asked, not detected.

| Wanted behaviour | What the platform gives | Design consequence |
| --- | --- | --- |
| Know which app is in use | Apps and categories are opaque tokens a parent picks on each device. The app gets a callback when a group’s usage passes a threshold. | Parents sort apps into groups once per device. All rules work on groups, not app names. |
| Know a movie is mid-way | Nothing. No playback state, title or time remaining from Netflix, YouTube, Disney+ and so on. | Use proxies: a “finish what I’m watching” grace period, typical episode lengths, or a one-tap “how long is left?” answer. |
| Spot a natural break | No app-switch or episode-end event. Only usage thresholds and scheduled windows. | Approximate with stepped thresholds, and let the person say “I’m at a break” for full credit. |
| Prompt the person | Local notifications, or a shield over the app with custom text and up to two buttons. | Notification is the gentle prompt. The shield is the firm one, kept for backstops. |
| Cover every screen | iPhone and iPad only. No Screen Time API on Apple TV or Apple Watch. | The living-room TV and rooftop cinema are out of reach, except through honesty prompts. |
| Children vs adults | A child account in Family Sharing can be locked so the child can’t remove the app. An adult authorises for themselves and can revoke it. | Kids get enforceable rules; adults get a coach they have opted into. |

Three things to prove in a technical spike before building the rest:

1. **Threshold reliability.** Developers report thresholds [firing immediately or not at all on iOS 26](https://developer.apple.com/forums/thread/819997). The spike measures how accurate they are on the family’s actual devices and iOS versions.
2. **The iOS 26.4 usage-data capability.** A new [“Family Controls App and Website Usage” capability](https://developer.apple.com/forums/thread/820283) arrived in 26.4. If it lets the app read per-app usage, break detection could be much better. Unknown until tested.
3. **What a shield button can do.** Confirm whether a tap on the shield can open the coach’s suggestion screen, or can only dismiss and notify.

## Decision: an update to Spotter, built as a separable module

Build it inside Spotter, in its own folder with its own extension targets, so it could be lifted into a stand-alone app later without a rewrite. Parent 1 confirmed this route on 23 Dec 2026.

|  | Update Spotter | Stand-alone app |
| --- | --- | --- |
| Rewards for the kids | Reuses quests, points, streaks and pocket money directly | Has to post results to Spotter’s server and Spotter still needs changes to show them |
| Parent view and challenges | Already there in the Family tab | Rebuilt, or a second app for parents to check |
| Getting it onto the kids’ phones | Existing family install route and device list | New bundle IDs, new install pipeline |
| What the coach knows | Steps, active minutes and sleep are on hand for choosing suggestions | Needs its own Health access |
| Apple approval | Family Controls approval needed for Spotter and each new extension | Same approval, for a fresh set of bundle IDs |
| iPad | Spotter must become a universal app first | Can target iPad from day one |
| Risk to what works | New extensions and entitlements go into an app the family already uses | None |
| Fit | A gym coach gains a screen-time feature; fine for the kids’ side, odder for adults | Clean single purpose |

The rewards tie-in decides it. The idea depends on a break being worth something to a child, and Spotter is where that value lives. iPads are in scope, so making Spotter a universal app is part of the work. If that proves awkward, the module can still be lifted into a stand-alone app.

## Functional requirements

These are draft requirements. Items marked **(assumed)** are guesses that the open questions at the end will confirm or change. Numbers such as minutes are starting defaults, all adjustable by a parent.

### A. Sorting screen use into groups

- **A1.** On each device, a parent sorts apps and categories into four groups: **Create and learn** (drawing, writing, music, learning apps, the family’s own apps), **Watch** (video and streaming), **Play** (games), and **Scroll** (social and short video).
- **A2.** Create and learn never triggers a prompt and never counts toward any budget.
- **A3.** An app nobody has sorted counts as Play until a parent sorts it. **(assumed)**
- **A4.** A child can ask for an app to be moved to Create and learn; a parent approves from their own phone.

* **A5. Review before sorting.** Behind the parent PIN, each child’s device shows the last seven days of use per app, so a parent can see what is actually used before sorting it into groups. Apple keeps this view on the device: it can be looked at there but not sent to a parent’s phone.
* **A6. Observation week.** For the first week the app only measures and shows this review. No prompts or blocks start until a parent has sorted the apps and switched the rules on.

### B. Budgets and when a prompt is due

- **B1.** Each person has a daily budget for Watch, Play and Scroll combined, with separate values for school days, weekends and holidays.
- **B2.** A prompt becomes *due* when the budget is used up, or after a long unbroken stretch (default 45 minutes) even with budget left.
- **B3.** A due prompt is never shown straight away. It waits for a natural break (section C).
- **B4.** Time in Create and learn, phone calls, and navigation never makes a prompt due.

* **B5. Own times for each person.** Every person has their own wind-down time and bedtime, each with separate values for school nights, weekends and holidays.
* **B6. Editable.** A parent edits a child’s times from the parent’s own phone, and the change reaches the child’s devices without touching them. Adults edit their own. Defaults by age are only starting values.

### C. Finding the natural break

- **C1. Watch.** When a prompt falls due during Watch, the person gets a quiet heads-up: “Finish what you’re watching, then take a break.” The break prompt follows after a grace period (default 25 minutes, roughly one episode).
- **C2. Movie mode.** From the heads-up, the person can tap “I’m watching a movie” and pick how long is left, up to a parent-set maximum (default 2.5 hours). The break prompt arrives when that time is up. For kids, each use is visible to parents.
- **C3. Play.** Games get a shorter grace (default 10 minutes) with the message “finish this round”.
- **C4. Scroll.** Feeds have no natural end, so the break prompt arrives as soon as it is due.
- **C5. “I’m at a break.”** At any point after the heads-up, one tap brings the suggestions forward. Stopping this way earns the most credit (section F).
- **C6.** If the spike shows the platform can report actual app switches or usage, the grace periods are replaced by real break detection.

### D. Suggestions at the break

- **D1.** The break prompt offers three things to do instead, each with a time estimate, and a “something else” option.
- **D2.** Suggestions come from a family activity list that parents edit: each activity has who it suits, how energetic it is, indoor or outdoor, how long it takes, and what hours it is allowed.
- **D3. Time of day.** After that person’s wind-down time (B5), only calm activities are offered: reading, drawing, stretching, getting ready for tomorrow, bed. Nothing energetic.
- **D4. What’s left today.** Suggestions favour the person’s unfinished Spotter quests, for example “1,800 steps to finish Step it up: a walk around the block does it.”
- **D5.** Outdoor activities are offered only in daylight, and not in rain if weather is available. **(assumed)**
- **D6.** The same suggestion isn’t shown twice in a row, and ones a person keeps skipping drop down the list.
- **D7.** A suggestion can involve someone else (“ask Dad for a swim”), which sends that person a notification. **(assumed)**
- **D8.** Optional: Claude writes fresh suggestions from the activity list and the day’s context, through Spotter’s existing relay and spend limits. The built-in list must work without it.

* **D9. On-screen alternatives.** Suggestions include apps from the person’s Create and learn group, for example a reading and comprehension game or mental maths, alongside off-screen activities. Tapping one opens the app where the platform allows it.
* **D10.** After wind-down time, a 10-minute learning block on the device is still offered, alongside calm off-screen activities. **(confirmed)**

- **D11. Smart balance.** Before choosing suggestions, the coach reads the person’s day so far from Apple Health: steps and exercise minutes against their goals, any workouts recorded and how recent, and learning minutes already done on the device.
- **D12. Which way to lean.** Behind on activity for the time of day: lead with physical suggestions. Goal already met, or a hard session recently (default: a workout in the last two hours, or 150% of the exercise goal): lead with mental ones. In between: a mix. Wind-down time (D3) still overrides and keeps things calm.
- **D13. Say why.** The prompt gives the reason in a line, for example “Big day of sport already: try 10 minutes of maths” or “You’ve been sitting a while: 1,500 steps gets you back”.
- **D14.** The judgement is a simple on-device rule first, so it works with no network. Claude (D8) can refine the wording and choice later.

* **D15. Daily targets.** Each person has an expected daily amount of physical activity (the existing exercise and steps goals) and of learning: 30 minutes across the whole day, done in short blocks of 10 minutes or less. A parent can adjust both numbers. **(confirmed)** The coach leans toward whichever is further from done, and every measured break activity counts toward its target. The aim is that both get completed by the end of the day.

### E. How firm it is

- **E1. Kids, step 1.** Heads-up notification (C1).
- **E2. Kids, step 2.** Break prompt with suggestions at the natural break.
- **E3. Kids, step 3.** If use continues, one reminder after 10 minutes.
- **E4. Kids, step 4.** If use still continues, the Watch, Play and Scroll groups are shielded until there is evidence that a break activity has been done (section I). No timer lifts it. Create and learn stays open. **(confirmed)**
- **E5. Backstops.** A parent-set bedtime and a hard daily ceiling shield those groups regardless, with a 5-minute warning. Movie mode can’t run past bedtime.
- **E6. “Ask for more.”** From the shield, a child can request extra time with a reason. A parent approves or declines from their phone.
- **E7. Adults.** Steps 1 to 3 only by default. Each adult can opt in to a shield for themselves, with a deliberate delay before it can be dismissed.
- **E8.** A child can’t remove the app or switch the rules off; changes need the parent PIN.

### F. Rewards (Spotter kids mode)

- **F1.** A new daily quest, working title **Screen smart**, joins the existing quests. Points come from logging something productive after stepping away from Watch, Play or Scroll, not from low screen time alone.
- **F2.** The productive thing can be on or off a screen. Off-screen activities are confirmed from Health data where possible (steps, active minutes) and by an honest tick otherwise, as existing quests do. On-screen ones are confirmed by time spent in a Create and learn app (default 10 minutes), which the device can measure itself.
- **F3.** Reaching step 4 or a backstop earns nothing for that prompt but takes nothing away. No negative points.
- **F4.** New badges and streaks for break-taking; points flow into the existing levels and pocket money without changing the weekly cap.
- **F5.** Parents can set a screen-related challenge (“no Scroll after dinner tonight”) through the existing challenge feature.

* **F6.** A productive activity can be logged at any time, not only after a prompt. One logged straight after a break prompt earns more than one logged unprompted. **(assumed)**
* **F7. Keeping it honest.** Parents choose which apps count as Create and learn, a minimum time applies before points are earned, and Screen smart has a daily points limit so a learning app left open can’t farm points.
* **F8.** Screen smart points are ordinary Spotter points: they count toward levels, streaks and pocket money under the existing weekly cap. **(assumed)**

### G. What parents and the family see

- **G1.** In the Family tab, parents see for each child: time today by group, prompts shown, breaks taken, movie-mode uses, extra-time requests and shields.
- **G2.** Parents set budgets, grace periods, wind-down time, bedtime and the activity list from their own phone; changes reach the child’s device without touching it.
- **G3.** A weekly summary per person: passive time against last week, breaks taken, most-chosen activities.
- **G4.** Adults see only their own detail. Children never see each other’s. Only group totals and break counts leave a device, never app names.

### H. Setup

- **H1.** A guided setup per device: Screen Time approval, sorting apps into groups, budgets, wind-down and bedtime.
- **H2.** Sensible defaults by age, so a child’s device works after approval and sorting alone.
- **H3.** A holiday switch that applies holiday budgets to the whole family at once.

* **H4. iPad.** Spotter runs on iPad in kids mode. Budgets are per child, so time on the iPhone and the iPad adds up to one total. Quests and points on the iPad come from the family server; steps and sleep still come from the child’s iPhone and Watch.
* **H5. One person per device.** No device is shared. Each iPhone and iPad is set up with its own user’s profile, so all use on a device counts toward that one person and the app never asks who is using it. **(confirmed)**

### I. Lifting the block: evidence of activity

- **I1. Evidence, not time.** The step-4 block lifts only when the app has evidence of a break activity done after the block began. Activity from earlier in the day doesn’t count, and each piece of evidence counts once.
- **I2. Physical evidence.** Read from Apple Health, the same data the suggestions use: exercise minutes, steps, or a recorded workout since the block began. Defaults: 15 exercise minutes, or 1,500 steps, or a workout of 15 minutes or more. Adjustable per person.
- **I3. Mental evidence.** Time in Create and learn apps since the block began, measured by Screen Time. One learning block is 10 minutes, and each completed block counts toward the 30-minute daily target (D15). This lifts the block automatically, without opening Spotter.
- **I4. Checking physical evidence.** Health data can’t be read while a device is locked, so the check runs when the person opens Spotter, and in the background where iOS allows. The block screen and Spotter show progress, for example “9 of 15 active minutes”.
- **I5. Either kind lifts it.** Physical or mental evidence both lift the block, whichever the coach suggested. What matters is that the expected daily amounts of activity and learning (D15) get done, not that a particular suggestion is followed. **(confirmed)**
- **I6. Where the data comes from.** Everyone in the family wears an Apple Watch, so exercise minutes, steps and workouts are available for each person. An iPad has no movement data, so a block on an iPad lifts on physical evidence relayed from that person’s iPhone through the family server, or on learning time on the iPad itself.
- **I7. Nobody gets stuck.** A parent can always lift a block from their own phone, and “Ask for more” (E6) stays available. Activities the device can’t measure, such as a paper book, drawing or a chore, lift the block with a parent’s OK. Where possible the child adds photo evidence, for example the pages read, and the photo is checked automatically (I12). With no photo, or a photo that doesn’t pass, the request waits for a parent. **(confirmed)**
- **I8. What lifting gives.** A fresh stretch of Watch, Play and Scroll time (default 30 minutes), inside the daily ceiling. **(assumed)** Bedtime and daily-ceiling blocks never lift on evidence.
- **I9. Late blocks.** After wind-down time, energetic activity isn’t suggested, so a block that starts then lifts on a 10-minute learning block (subject to I16), a checked photo or a parent’s OK, and no more than twice in the evening (I18). **(confirmed)**

* **I10. Evidence photos.** A photo is taken inside Spotter at the time, not picked from the library. It goes to the parents only, never to a sibling, and is deleted from the server after 24 hours. **(assumed)**
* **I11. Parent requests.** A request reaches both parents as a notification with approve and decline buttons; either parent’s answer settles it and the child is told straight away.

- **I12. Automatic photo check.** Claude checks the photo against the activity the child says they did, through Spotter’s existing AI relay. If it plainly matches, the block lifts straight away, without waiting for a parent. **(confirmed)**
- **I13. Parents are told.** Every automatic approval sends both parents a notification with the photo, what was claimed and the result. A parent can reverse it, which puts the block back. **(assumed)**
- **I14. When the check can’t decide.** An unclear or failed check, no network, or the child’s monthly AI allowance being used up all fall back to a parent’s OK (I11). The child is told which it is.
- **I15.** Photo checks are limited per day (default three) so they stay the exception to measured evidence. **(assumed)**

* **I16. Learning beyond the daily target.** Until the 30 learning minutes are done, a learning block always lifts a screen block. After that, another learning block lifts one only if the child has also met their physical activity goal for the day. If they haven’t, only physical evidence, a checked photo or a parent’s OK lifts it. **(confirmed)**
* **I17. Physical goal used for I16.** The child’s daily exercise-minutes goal in Spotter (60 minutes by default). **(confirmed)**
* **I18. Two lifts in wind-down.** Once a person’s wind-down time starts, at most two more blocks can be lifted that evening. **(confirmed)**
* **I19. Then quiet until morning.** After the second lift’s time is used, Watch, Play and Scroll stay blocked until morning, with no more prompts, suggestions or requests. The block screen simply says it’s time for bed. A parent can still lift it from their own phone.

## Out of scope and risks

Version 1 covers iPhone, and iPad if confirmed, and leaves the rest out.

**Out of scope for v1**

- Apple TV, the rooftop cinema, consoles and any non-Apple screen. No API reaches them.
- Blocking anything on the Apple Watch. SchoolTime Mimic already handles the school-hours watch face.
- Web filtering, content ratings and contact limits. Apple’s own Screen Time settings stay in charge of those.
- Reading what is being watched, or reporting app names to parents.

**Risks**

| Risk | Effect | Mitigation |
| --- | --- | --- |
| Usage thresholds fire early, late or not at all | Prompts arrive mid-show, which is the exact failure this app exists to avoid | Spike first (section on the API). Bias every timing toward late, never early. |
| Movie mode becomes the loophole | Every session becomes “a movie” | Parent-set cap per day, visible to parents, no points for the break that follows an over-long movie. |
| Family Controls distribution approval | No TestFlight or family install until Apple approves each bundle ID; can take weeks | Request approval at the start. Develop on devices plugged into the Mac meanwhile. |
| Grace periods are guesses | A 25-minute grace ends mid-episode on a 45-minute show | Per-app-group grace lengths, tunable by parents; “I’m at a break” always available. |
| Kids treat it as another limit to beat | Same outcome as Apple’s limits | Rewards lead, shields trail. Review the first two weeks of data before tightening anything. |
| Extension memory limit | The monitor extension can do very little work | Keep it to reading shared settings and setting shields, as SchoolTime Mimic does. |

## Build order

The spike and the Apple request come first, because both can change or delay everything after them.

1. **Apple request (Parent 1).** Ask for the Family Controls distribution entitlement for the Spotter bundle ID and for each new extension: activity monitor, shield screen, shield buttons and usage report. Approval can take days to weeks.
2. **Spike.** On one child’s iPhone, plugged into the Mac: measure threshold accuracy, test the iOS 26.4 usage capability, test what a shield button can open, and time how quickly new steps and exercise minutes from the Watch and iPhone become readable by the app. Write up what was found before going on.
3. **Foundation.** Spotter as a universal app; the screen-time module and its extensions; setup, app sorting, the review screen and the observation week (A, H).
4. **Coach.** Budgets, heads-up, grace periods, movie mode, break prompt and suggestions (B, C, D).
5. **Ladder and backstops.** Reminder, the evidence-based block, bedtime, daily ceiling, ask for more (E, I).
6. **Rewards and family view.** Screen smart quest, badges, parent view, remote settings, weekly summary (F, G).
7. **Adults.** Parent 1’s and Parent 2’s iPhones with the opt-in rules (E7).

## Open questions

The big choices are made (see Scope for version 1). These remain.

**Shape of the build**

- [ ] Which iPads are in scope for version 1: one each for the older child and the younger child, or others too?
- [ ] Can a parent reverse an automatic photo approval? Draft answer: yes, and the block returns.
- [ ] What should happen on the iPad while the Apple approval is pending: wait, or run development builds from the Mac?

* [ ] How long are evidence photos kept? Draft answer: 24 hours.
* [ ] How much Watch, Play and Scroll time does each lift give, in the day and in wind-down? Draft answer: 30 minutes for both.
* [ ] How much time does a completed activity earn back, and how many times a day?
* [ ] Which calm activities should be offered after wind-down time?

**Tuning**

- [ ] After reviewing a week of each child’s usage: which apps go in Create and learn, and where do games like Roblox sit?
- [ ] Do Parent 2 and the older child already use Spotter day to day, or only Parent 1 and the younger child?
- [ ] Starting daily budgets for each person on school days, weekends and holidays.
- [ ] Starting wind-down and bedtime values for each child (editable afterwards).
- [ ] First activity list: what would you want suggested for each child, and for you and Parent 2?
- [ ] Do Screen smart points count toward pocket money under the existing $15 weekly cap, or sit outside it?
- [ ] Should Apple’s existing Downtime and app limits be switched off once this runs, or kept as a safety net?
- [ ] Do the kids’ devices get used by more than one person?
- [ ] Should Claude write the suggestions, or is a fixed list enough for v1?

## Sources

- Spotter and SchoolTime Mimic code and READMEs, `tristanlovell-star/glowing-octo-sniffle` (branches `main` and `claude/personalized-gym-workout-app-sf8iif`), read 23 Dec 2026.
- [Screen Time APIs showing severe inconsistencies](https://developer.apple.com/forums/thread/819997), Apple Developer Forums.
- [iOS 26.4: No way for users to only approve Screen Time without data access?](https://developer.apple.com/forums/thread/820283), Apple Developer Forums.
