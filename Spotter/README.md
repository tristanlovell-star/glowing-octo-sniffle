# Spotter

A personal gym coach for iPhone. It builds a training program around **you** and
the **equipment your gym actually has**, coaches you through each session, and
adapts on the spot when the machine you want is taken.

Set up by default for **Snap Fitness New Farm** (you confirm the equipment on
your first walk-through).

| Today | In a workout | Machine busy | Travel mode |
| --- | --- | --- | --- |
| ![Today](Docs/today.jpg) | ![Workout](Docs/workout.jpg) | ![Machine busy](Docs/busy.jpg) | ![Travel](Docs/travel.jpg) |

## What it does

| | |
| --- | --- |
| **Learns your gym** | Photograph the equipment and the AI coach works out what's there, or tick it off a checklist. Your photos are kept, so exercises show *your* machine. |
| **Designs your program** | From your experience, goal, days per week, session length, injuries and anything else you tell it. |
| **Machine busy?** | One tap during a workout: swap to an alternative that trains the same muscles on free equipment, or re-order the session and come back to it. |
| **Shows you how** | Every exercise has start/finish demonstration photos and step-by-step instructions. |
| **Equipment help** | A plain-English guide for each kind of machine: how to set it up, tips, common mistakes, and what you can do on it. Or send the coach a photo and ask. |
| **Tracks and coaches** | Log weight, reps and effort for each set. Next session it tells you what to lift, spots plateaus and personal bests, and flags when recovery looks poor. |
| **Apple Health** | Reads weight, resting heart rate, sleep, steps, VO2 max and workouts; saves each session as a strength workout; picks up your Apple Watch heart rate for the session. |
| **Live in Fitness** | On iOS 26 or later the session runs as a live Apple Health workout from the moment you start, so it shows in Fitness and fills your rings as you go. On older versions it's saved when you finish. |
| **Apple Music** | Play, pause and skip from the workout screen. Spotter notes what was playing for each set and, after a few sessions, shows which artists and genres go with your best lifting (Progress tab). |
| **Apple Watch** | Start a workout on the phone and it starts on your Watch too. The Watch records heart rate and energy, shows the current exercise, taps your wrist when rest is over, and lets you log a set (reps with the crown, then effort) without getting your phone out. Spotter then tracks your peak heart rate per set and how fast it recovers between sets. |
| **Recovery score** | Each day, a 0–100 score from last night's sleep, heart-rate variability and resting heart rate against your own 30-day normal, plus recent training. On a run-down day Spotter holds weight increases back. Sleep can come from an Apple Watch or any sleep app that saves to Health. |
| **Food diary** | Log meals by photo, by describing them, or by typing calories in. The AI coach estimates calories, protein, carbs and fat item by item; you correct anything and say how much you ate. Shows eaten vs a target set from your goal, and active and resting calories burned from Apple Health. |
| **Body composition** | Reads weight and body fat from your scales via Apple Health. Protein is set from lean mass, fat loss is paced to your body-fat level, and the calorie target corrects itself from your food log and scale trend. Set a body-fat or weight goal to see how long it should take. |
| **What to eat next** | Through the day Spotter suggests meals you've logged before, sized to the calories and protein you have left, with one-tap logging. The AI coach can offer more ideas built on your usual meals. |
| **Kids mode** | A phone can be set up for a child: daily quests fed by steps, active minutes and sleep, a plate check that shows food groups and portion (never calories), points, streaks, badges and pocket money. A buddy that reacts when tapped, a daily mystery sticker to collect, and confetti for big wins keep it fun. |
| **Family** | Everyone's progress today against their own goal, cheers (with push notifications), and a shared goal you name yourselves, such as walking to Grandma's, that adds up the whole family's steps. Only activity is shared. Grown-ups can open each kid to see their quests, points and pocket money, send a message, mark pocket money as paid, or set a challenge for bonus points. |
| **Travel mode** | Photograph a hotel gym and get a temporary program that mirrors your usual one with what's available. Your home program resumes where you left off. |

## Screen time coach

For the kids, on iPhone and iPad. Instead of a blunt limit, the coach waits for a natural break,
suggests something better to do, and rewards taking the break with Screen smart points.

- A parent sets it up on each kid's device: the padlock on Today → Screen time coach. They approve
  Screen Time access, sort apps into four groups (Create and learn, Watch, Play, Scroll) and can look
  at the last seven days of use before switching the rules on.
- Create and learn is never limited. Watch, Play and Scroll share a daily budget. When it's used, or
  after 45 minutes without a break, the kid gets a heads-up, then a break prompt with three ideas,
  then one reminder, and only then are those apps paused.
- Paused apps come back after 10 minutes in a learning app, some movement (from Apple Health), a
  photo of what they did, or a parent's OK. Bedtime and a daily limit sit behind all of it.
- Parents see each kid's day on the Family screen, answer requests, unlock or add time, and change
  every setting from their own phone.
- A kid's iPad joins with a code from their iPhone, and time on both adds up.

App names never leave a kid's device: the family server only gets minutes per group and counts.

- Requirements: [Docs/screen-time-requirements.md](Docs/screen-time-requirements.md)
- How it's built, what differs from the requirements and what isn't proven yet: [ScreenTime/CLAUDE.md](ScreenTime/CLAUDE.md)
- Apple developer account setup: [ScreenTime/APPLE-SETUP.md](ScreenTime/APPLE-SETUP.md)
- What the early device tests found: [Docs/screen-time-spike-findings.md](Docs/screen-time-spike-findings.md)

## The AI coach (optional)

Three features use Claude: recognising equipment in photos, designing the
program, and the Coach chat tab. They need a Claude API key, which you paste
into the app (Settings › AI coach). Create one at
[console.anthropic.com](https://console.anthropic.com) › API keys.

- The key is stored in the iPhone Keychain and sent only to Anthropic's API.
- Your photos, profile and training log are sent to the API only when you use
  those three features.
- Usage is billed to your Anthropic account: typically a few cents per photo
  scan or program design.

### Sharing the app without making testers enter a key

To let other TestFlight testers use the AI features without their own key,
build a shared key into the app:

1. In the [Anthropic Console](https://console.anthropic.com), create a
   **separate workspace** for Spotter, give it a **monthly spend limit**, and
   create an API key in it. That limit is the real cap on what the shared key
   can cost you, and the workspace's usage page is where you monitor it.
2. In GitHub, go to **Settings → Secrets and variables → Actions → Secrets**
   and add `SPOTTER_CLAUDE_KEY` with that key.
3. Optional: under **Variables**, add `SPOTTER_AI_MONTHLY_LIMIT` (US dollars
   per phone per month; default 20). The app stops using the shared key on a
   phone once that phone's estimated spend for the month reaches it.
4. Run a TestFlight build.

A key you enter yourself in Settings always takes priority over the shared one,
so your own usage stays on your own key and the shared key's usage is your
testers'. Each phone also shows its own usage under **Settings › AI usage this
month**.

The shared key is scrambled inside the app but can be recovered by someone
determined who has the app file. Keep it to a dedicated key with a spend
limit, share builds only with people you trust, and revoke the key in the
Console if you ever need to cut access.

### Installing on a child's iPhone (no TestFlight)

Apple doesn't allow TestFlight for children under 13, so there's a second
route: the **Spotter Install** workflow builds the app for direct install and
publishes it on a small [fly.io](https://fly.io) server. Family members open
the server's `/install` page in Safari, type the family code, and tap Install.

One-time setup, as repository secrets:

- `FLY_API_TOKEN`: a fly.io token.
- `SPOTTER_FAMILY_CODE`: a passphrase you choose. It gates the install page,
  so pick something a stranger wouldn't guess (four random words is good).
- `SPOTTER_DEVICES`: one phone per line as `Name=identifier`, for example
  `Sofia iPhone=00008120-000A1B2C3D4E5F6G`. To find the identifier, plug the
  iPhone into a Mac, select it in Finder, and click the line of text under its
  name until it shows the UDID; right-click to copy. A phone has to be in this
  list before the build is made, so add new phones and publish again.

Then bump the number in `Spotter/INSTALL` and push (or run the workflow from
the Actions tab once it's on the default branch). The run's summary shows the
install page address. Directly installed builds work for a year; publish again
before then.

**Without a key everything else still works**: equipment checklist, a built-in
program planner, machine-busy alternatives and re-ordering, progression
targets, coach insights, Apple Health and travel mode all run on the phone.

## Getting it onto your iPhone (TestFlight from GitHub, no Mac needed)

This uses the same setup as Bus Times (see the main README for the one-time
Apple steps). You need an Apple Developer account and the `TEAM_ID` variable
and `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` secrets already in this repo.

1. **Register a bundle ID** at
   [developer.apple.com](https://developer.apple.com/account/resources/identifiers/list):
   Identifiers → **+** → App IDs → App, e.g. `com.yourname.spotter`.
   Tick the **HealthKit** capability.
2. **Create the app record** in
   [App Store Connect](https://appstoreconnect.apple.com/apps): **+ → New App**,
   iOS, a unique name (e.g. "Spotter Gym Coach"), that bundle ID, any SKU.
3. **Add a repository variable** in GitHub (Settings → Secrets and variables →
   Actions → Variables): `SPOTTER_BUNDLE_ID` = your bundle ID.
4. In GitHub, go to **Actions → Spotter TestFlight → Run workflow**. About 15
   minutes later, plus Apple's processing time, the build appears in the
   TestFlight app on your iPhone.

## First run

1. **AI coach**: paste your Claude API key, or skip.
2. **Apple Health**: connect, and allow the categories it asks for.
3. **Your gym**: go to the gym and photograph the equipment (wide shots are
   fine), tap *Identify equipment*, then check the list. No key? Use the
   *Typical 24/7 gym* preset and untick what isn't there.
4. **About you**: experience, goal, schedule, injuries, and anything else.
5. **Build my program.**

## Building from a Mac

```sh
cd Spotter
brew install xcodegen
xcodegen generate
open Spotter.xcodeproj
```

Set `BASE_BUNDLE_ID` in `project.yml` and pick your Team under Signing &
Capabilities. Needs Xcode 15+ and iOS 17+. HealthKit needs a real iPhone.

## Project layout

```
App/         App entry point, icon, HealthKit entitlement
Watch/       Apple Watch app (records the workout, mirrors it to the phone)
Shared/      Messages the phone and watch exchange
Server/      The family server on fly.io: direct-install page, family sharing,
             and the relay that keeps the Claude key off the phones
Core/        Data model, exercise library, program builder, coaching logic,
             Claude API client, Apple Health, storage
UI/          SwiftUI screens
Resources/   exercises.json and demonstration photos (bundled in the app)
Tools/       build_library.py (rebuilds Resources), make_icon.py
```

## Exercise library

139 exercises with photos and instructions, curated from the public-domain
[Free Exercise DB](https://github.com/yuhonas/free-exercise-db) (Unlicense) and
tagged with a movement pattern and the equipment each one needs. To add or
change exercises, edit the `CURATED` table in `Tools/build_library.py` and run:

```sh
python3 Tools/build_library.py
```

## Not medical advice

Spotter gives general training guidance. If something hurts in a way that
isn't normal training soreness, stop and see a professional.
