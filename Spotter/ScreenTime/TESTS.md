# Screen time lab: test scripts

One script per spike question. Each says what to tap, what to do, how long to wait and what to write
down. After each session, export the log and send it with your notes.

**The log never contains app names or usage detail**: only times, event names and counts. It is safe
to send. Anything you see on screen that names apps (the 7-day report, the direct usage list) stays
on the phone; describe it in words if it matters.

## Before you start

**Results so far** are in `../Docs/screen-time-spike-findings.md`, which ends with the tests still
needed, in priority order. After pulling new changes, run the app again from Xcode to update the phone.

### Install the lab build (Mac mini, about 15 minutes the first time)

```bash
git fetch origin && git checkout claude/screen-time-spike && git pull
cd Spotter
# Local only: don't commit this change.
sed -i '' 's/com.example.spotter/com.tristanlovell.spotter/; s/DEVELOPMENT_TEAM: ""/DEVELOPMENT_TEAM: "YOUR_TEAM_ID"/' project.yml
brew install xcodegen   # once
xcodegen generate
open Spotter.xcodeproj
```

In Xcode: choose the **SpotterLab** scheme (not Spotter), plug in the phone, choose it as the
destination, press Run. Xcode needs to be recent enough to know iOS 26.5; if it reports an unknown
name such as `openParentalControlsApp`, update Xcode.

- It replaces Spotter on that phone and keeps its data. The home screen name becomes "Spotter Lab".
- To go back, install the normal build again from TestFlight or the family install page.
- **If signing fails** naming an entitlement, tell me which one. The two most likely are
  `healthkit.background-delivery` and `family-controls.app-and-website-usage`; either can be removed
  from `ScreenTime/Lab/SpotterLab.entitlements` to get going, at the cost of test 7 or test 3.

### Open the lab

- Grown-up's phone: Today → Settings → **Screen time lab**.
- Child's phone: the Grown-ups button → PIN → **Screen time lab**.

### Set up once per phone

1. Section 1: choose "Me" on your phone or "A child in the family" on a child's phone, then tap
   **Ask for Screen Time access**. On a child's phone a parent signs in. Write down the status shown
   afterwards (`approved` or `approvedWithDataAccess`) and exactly what the permission screen offered.
2. Section 2: pick one or two apps for **Fun** (something easy to leave open, like YouTube or a game)
   and one or two different apps for **Create and learn** (say Notes or Swift Playgrounds).
3. Have a stopwatch ready on another device.

Run tests 1, 2, 4 and 5 on **your phone first** (individual), then repeat 1 and 5 on **one child's
phone** (child). Differences between the two are a result in themselves.

---

## Test 1 · How accurate are the time thresholds?

*Question: when we ask to be told after 1, 5, 10, 15 and 25 minutes of use, when are we actually told?*

1. Close every Fun app. In section 3, leave "Count earlier use today" **off**.
2. Tap **Start accuracy test**. Leave the lab straight away, open a Fun app and start the stopwatch
   the moment it appears.
3. Keep that app on screen, phone awake, for 26 minutes. Don't switch apps.
4. Return to the lab and export the log.

Write down: the stopwatch time when you came back; whether the screen dimmed or locked at any point.

Then a second run, same day, with "Count earlier use today" **on**: tap Start and just watch the log
for two minutes without opening a Fun app. Write down whether thresholds fire at once.

*What the log shows:* a `threshold lab.accuracy min.NN sinceStart=…` line per threshold. Comparing
`sinceStart` with 1, 5, 10, 15 and 25 minutes gives the error at each.

## Test 2 · Can stepped thresholds reveal a break?

*Question: if we ask to be told every minute of use, do the gaps between callbacks show when the child stopped and restarted?*

1. Set "Break-detection step" to **Every 1 min**. Tap **Start break-detection test**.
2. Follow this exact pattern with the stopwatch, using a Fun app:
   - use for 5 minutes
   - home screen, phone face down, for 3 minutes
   - use for 4 minutes
   - switch to a non-Fun app (say Settings) for 2 minutes
   - use for 3 minutes
   - switch away for 20 seconds, then back, and use for 3 more minutes
3. Export the log. Write down the clock time of each change.
4. Repeat once with **Every 2 min**, and once with **Every 5 min** using a longer pattern
   (15 minutes on, 5 off, 15 on).

*What the log shows:* `sinceLastCallback=` should be about one step while using and longer across a
break. The findings will say how short a break can be and still be seen, and how many steps the
system accepts (the 1-minute test asks for 30).

## Test 3 · The iOS 26.4 direct usage reading

*Question: what does the new capability return, and does it work here at all?* Needs iOS 26.4 or later.

1. Check the status in section 1. If it says `approved` (not `approvedWithDataAccess`), tap **Give
   access back**, then **Ask for Screen Time access** again and look for an option that mentions
   app and website data. Write down what you see.
2. In section 6, tap **Read usage directly** with "Ask for live data" off. Wait up to 30 seconds.
3. Use a Fun app for 2 minutes, come back, turn "Ask for live data" **on**, and read again.
4. Repeat on a child's phone under child authorisation.

Write down: whether app names appeared; whether the last 2 minutes showed up in the live read and in
the cached read; any error text.

*What the log shows:* one `direct usage read:` line of counts, with `ended=finished`, an error, or
`stoppedAfter30s`. Remember Apple says this only works for the public in the EU, so this tells us what
the data looks like, not that we can ship it.

## Test 4 · What can the block screen's buttons do?

*Question: what is the best route from "tap the block screen" to "land on the suggestions screen"?*

For each row: set the route in section 4, tap **Shield the Fun group now**, swipe Spotter away in the
app switcher, open a Fun app, tap **Show me ideas**, and write down exactly what happens.

| Run | "Main button tries" | "Also post a notification" |
|---|---|---|
| a | Close the app | off |
| b | Defer (redraw) | off |
| c | Nothing | off |
| d | Open Spotter (iOS 26.5) | off |
| e | Close the app | on |
| f | Nothing | on |
| g | Open Spotter on ideas (iOS 26.5) | off |

Run g was added after the first session: runs a to f are done (see
`../Docs/screen-time-spike-findings.md`). For g, the hoped-for result is one tap landing straight on
the "Suggestions would go here" placeholder, from Spotter swiped away. Also note what the block
screen's subtitle says in run g, and the "Block screen drawn" count in section 4 before and after.

For e and f: does a notification appear, how quickly, and does tapping it open Spotter on the
"Suggestions would go here" placeholder? Also tap **Not now** once and note what it does.
Finish with **Lift the shield**.

Write down for each run: where you ended up (home screen, still on the block screen, Spotter,
Spotter on the placeholder), and how many taps it took.

*What the log shows:* `block screen drawn`, `main button tapped … trying …`, then either
`Spotter came to the front`, `opened from the block screen's notification` and
`suggestions placeholder shown`, or nothing.

## Test 5 · Can learning time lift the block with Spotter closed?

*Question: can the monitor extension lift a shield after 10 minutes in "Create and learn", without Spotter running?*

1. In section 4 leave "Learning time to earn" at **10 min**. Tap **Shield Fun, lift after 10 min of learning**.
2. Swipe Spotter away in the app switcher. Check a Fun app shows the block screen.
3. Use a Create and learn app for 11 minutes by the stopwatch.
4. **Without opening Spotter**, open the Fun app. Is it unblocked? Write down the stopwatch time.
5. Now open the lab and export the log.
6. Repeat once with the phone restarted between steps 1 and 3 (restart, unlock, then go straight to
   the learning app).

*What the log shows:* `threshold lab.learn learn.10 sinceStart=…` then `shield lifted from the
monitor; shieldStillOn=false`, with no `Spotter launched` line in between.

## Test 6 · The usage review

*Question: what can the report extension show for the last seven days, and can any of it leave the extension?*

1. Section 5 → **Last 7 days, per app**. Wait for it to draw; note how long it takes.
2. Check three apps against Settings → Screen Time → See All App & Website Activity → Week.
3. Go back. Does "Report wrote to shared storage" say yes?
4. Repeat on a child's phone. Then, on **your** phone, see whether the report shows anything for the
   children's devices ("Devices in the data").

Write down: draw time; whether totals match Settings (roughly, exactly, not at all); whether days
with no use appear; the shared-storage line.

*What the log shows:* a `report built: devices=… days=… apps=…` line only if the extension was able
to write outside its sandbox. Its absence is the answer Apple's documentation predicts.

## Test 7 · How quickly does Watch activity reach the phone?

*Question: after a walk or workout on the Watch, when can Spotter on the phone read it: with the app open, in the background, and while locked?*

Do this on the phone of someone wearing a Watch. Turn on **Watch Health in the background** in
section 7 and allow access. Then three runs, each a brisk 10-minute walk recorded as an Outdoor Walk
workout on the Watch:

| Run | Phone during the walk and for 15 minutes after |
|---|---|
| a | Spotter open on the lab screen, phone awake |
| b | Spotter in the background (press home), phone unlocked and in use now and then |
| c | Phone locked in a pocket the whole time; Spotter not opened beforehand since a restart of the app |

Each run: tap **Mark: activity starting now**, walk, end the workout on the Watch, tap **Mark:
activity finished now** (for run c, do the marks on a second run-through or note the clock times on
paper instead). After 15 minutes open the lab, tap **Read today's totals now**, and export.

Also do one run with **no workout started**: just walk for 10 minutes wearing the Watch, phone locked.

*What the log shows:* `health` lines saying when Spotter was told of new steps, exercise minutes and
workouts, whether the app was open or in the background, whether the phone's data was unlocked, and
how old the newest sample was by then. Apple documents that Health data can't be read while locked;
this measures what that means in minutes.

## Test 8 · iPad

*Question: what breaks on iPad, and does Family Controls behave the same there?*

No universal-app work is done in the spike. Two checks:

1. Install the lab build on an iPad as it is (it will run in iPhone-size mode). Run the "Set up
   once" steps and test 1 up to the 5-minute threshold. Write down the iPadOS version, whether
   permission, the app picker, thresholds and the block screen all work, and what looks wrong.
2. If a child uses an iPhone and an iPad on the same day, open the 7-day report on each and note
   whether each device shows only its own usage or both.

I will add a written list of what a proper iPad version needs (layout, Health, Watch, pictures) and
how two devices' group totals would be added up on the family server to the findings.

## Test 9 · Can a parent's change reach a child's phone without anyone opening Spotter?

*Question: do silent pushes arrive and get acted on while Spotter is in the background, closed, or the phone is locked?*

**Tell me before you start this one**: it needs a small family server update, which I'll deploy when
you say so. Then, in section 8, type the family server's address once on each lab phone, and make
sure notifications are allowed.

On one phone, "Send to: This phone", "Push does: Write a new setting", "Send after 30 s". For each
row tap **Send silent push**, put the phone in the state shown within 30 seconds, wait 2 minutes,
then open the lab and see whether "Setting on this phone" changed.

| Run | Phone state when the push is due |
|---|---|
| a | Spotter open |
| b | Spotter in the background, phone unlocked |
| c | Spotter in the background, phone locked |
| d | Spotter swiped away in the app switcher, phone unlocked |
| e | Spotter swiped away, phone locked |
| f | Low Power Mode on, Spotter in the background |

Then repeat b and d with "Push does: Lift the shield" after shielding the Fun group, and check the
Fun app without opening Spotter. Do b five times in a row a minute apart to see whether the system
starts holding them back. If a second lab phone is available, send from yours to a child's.

*What the log shows:* `asked server for silent push` then, if it arrived, `silent push arrived:
action=… app=… unlockedData=…` with the delay between them. Whether a notification extension is
worth testing as a second route depends on these results.

---

## Sending results

Lab → **Export the log** → AirDrop or Messages to yourself, then attach it here with your notes.
Use **Add a note to the log: test starting** before each test and tell me the order you ran them.
Use **Clear the log** between sessions if it gets long (export first).
