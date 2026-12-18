# Earshot

An always-on listener for iPhone and Apple Watch. It picks up the conversations
in your day, pulls out what matters, and emails you one **day pack** each
evening:

- **Commitments** you made, **actions** for you, and things you **delegated**
  or are owed
- **Agreements** and decisions, **key points**, and **critical context**
- An overview: what the day amounted to, what to do first, who to chase, and
  anything it wasn't sure about

| Today | A conversation | The day pack | Context book |
| --- | --- | --- | --- |
| ![Today](Docs/today.jpg) | ![Conversation](Docs/conversation.jpg) | ![Day pack](Docs/pack.jpg) | ![Context](Docs/context.jpg) |

It is not a transcript of your day. Silence is never recorded, small talk and
background chatter are dropped, and each note carries the few words that back
it up.

## How it works

```
 iPhone or Watch mic ──► voice gate ──► conversation ──► transcript ──► notes ──► day pack
   always listening       records only    closes after      on the       Claude,    emailed at
                          during speech   2 min silence     iPhone       text only  6 pm
```

1. **Listen.** The microphone runs all day, with the phone locked in your
   pocket. Sound is checked in memory against the background level; only when
   someone is speaking is anything written to disk (plus the second before, so
   first words aren't clipped).
2. **Group.** Speech separated by less than two minutes of silence is one
   conversation. Anything under eight seconds of speech is thrown away.
3. **Transcribe on the phone.** Apple's on-device speech model turns each
   conversation into text. Audio never leaves the iPhone and is deleted once
   transcribed (unless you choose to keep it).
4. **Write notes.** The text, your context book and what was in your calendar
   at the time go to Claude, which writes the notes and decides whether the
   conversation was worth keeping at all.
5. **Day pack.** At the time you choose (6 pm by default) the app finishes any
   outstanding notes, writes the overview and emails the pack. Then it stops
   listening for the night.

### Battery

The expensive things are kept rare:

- Listening is a loudness check on each tenth of a second of audio, not speech
  recognition. Nothing is encoded or saved during silence.
- Transcription, the heavy step, runs once per conversation after it ends. In
  Settings you can defer it to **only while charging** or **the end of the
  day**, and it always waits in Low Power Mode.
- The network is used once per conversation (a few kilobytes of text) and once
  for the email.

I haven't been able to measure it on a device. Apps that record continuously in
the background typically cost a few percent of an iPhone battery per hour, and
this does less work than they do, but treat the first few days as a trial and
adjust the settings above.

### The context book

The **Context** tab is what Earshot knows about your world: a paragraph about
you, and entries for people, organisations, projects, terms and standing facts.

- It's given to Claude with every conversation, so "Marcus" becomes "Marcus
  Webb, delivery lead" and jargon is understood.
- Names and terms from it are also given to the speech recogniser, so they're
  more likely to be spelled right in the first place.
- **It updates itself.** When a conversation reveals who someone is or what a
  project is about, Earshot adds an entry marked *Learned*. Each day pack lists
  what was added.
- **You correct it.** Tap an entry to fix it (it then counts as confirmed and
  is never overwritten), swipe to remove it (it won't be learned again), or add
  your own. *Write the notes again* on any conversation re-does its notes with
  the book as it is now.

### Calendars

Earshot looks at what was in your calendar when a conversation happened, so notes
are labelled with the right meeting and the people invited.

- **The iPhone's calendars** are used once you allow access.
- **A work calendar by link** (Settings › Work calendar), for one that can't be
  added to the phone. Paste the calendar's published ICS link (in Outlook on the
  web: Settings › Calendar › Shared calendars › Publish a calendar, "Can view all
  details"). Meeting titles, invitees and the invitation text are read from it,
  including repeating meetings. The link is kept in the Keychain and fetched only
  from the phone, about every half hour while conversations are being processed.

### iPhone and Apple Watch

The **iPhone** does the all-day listening, because it has the battery for it.

The **Watch app**:

- shows whether the phone is listening, and today's counts
- **Mark moment**: flags what's being said right now as important, so the notes
  give it extra weight
- pauses and resumes the phone
- **Record on Watch**: for when the watch is the better microphone (phone in a
  bag or left on your desk). The watch records with the same voice gate, the
  phone stands down so nothing is captured twice, and recordings transfer to
  the phone for notes. It stops by itself after ten minutes of silence to
  protect the watch battery.

### Shortcuts and the Action Button

*Start Listening*, *Pause Listening*, *Mark This Moment* and *Send Day Pack
Now* are available in Shortcuts and Siri. A Shortcuts automation such as "at
7:30 on weekdays" or "when I arrive at work" running *Start Listening* starts
the day without a tap.

## Things to know

- **Starting each morning.** iOS only lets an app turn the microphone on while
  it's on screen, so listening has to be started by opening the app (or by the
  Shortcuts automation above, which opens it). Once started it runs all day.
- **The orange dot.** iOS shows its microphone indicator whenever Earshot is
  listening, including while paused (pausing keeps the microphone session open
  so it can resume by itself, but records and keeps nothing). *Stop* turns the
  microphone off completely.
- **Phone calls aren't captured.** iOS gives the microphone to the call.
  Listening resumes when the call ends. On a call, *Record on Watch* will pick
  up your side.
- **Who said what is a best guess.** There are no speaker labels. Louder speech
  is hinted to Claude as probably yours, and it's told to rely on what's
  actually said. Notes it isn't sure about are marked, and listed under *Open
  questions* in the pack.
- **In a pocket** the phone hears less well than on a table. If notes are thin,
  raise *Pick up* in Settings or use the watch.
- **Recording other people** can be restricted by law and by workplace rules,
  and the rules differ between states and countries. Tell the people you talk
  to, and pause Earshot when a conversation shouldn't be recorded.

## What you need

- iPhone on **iOS 26** or later (for on-device transcription); Apple Watch on
  watchOS 11 or later (optional)
- A **Claude API key** ([console.anthropic.com](https://console.anthropic.com)
  › API keys), pasted into Settings. Stored in the iPhone Keychain and sent
  only to Anthropic. By my estimate a busy day of meetings costs roughly a dollar or less.
- An **email service key** so the pack can be sent unattended (an app can't
  send email by itself without you tapping Send). Either:
  - [Resend](https://resend.com): a free account can send to the address you
    signed up with, using the default From address; or
  - AgentMail: an API key and the address of the inbox to send from.

  Without one, the pack is still made each evening and you get a notification
  to open and share it.

## Getting it onto your iPhone (TestFlight from GitHub, no Mac needed)

This uses the same setup as Bus Times and Spotter (the `TEAM_ID` variable and
`ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` secrets already in this repo).

1. **Register two bundle IDs** at
   [developer.apple.com](https://developer.apple.com/account/resources/identifiers/list):
   e.g. `com.yourname.earshot` and `com.yourname.earshot.watchkitapp`. No
   special capabilities are needed.
2. **Create the app record** in
   [App Store Connect](https://appstoreconnect.apple.com/apps): **+ → New App**,
   iOS, a unique name, the first bundle ID, any SKU.
3. **Add a repository variable** in GitHub (Settings → Secrets and variables →
   Actions → Variables): `EARSHOT_BUNDLE_ID` = the first bundle ID.
4. Start an upload: once this is on the default branch, **Actions → Earshot
   TestFlight → Run workflow**. Before that, add a file `Earshot/TESTFLIGHT`
   containing a number and push it; changing that file starts an upload.

## First run

1. Allow the microphone, notifications and calendar, and it starts listening.
2. **Settings**: paste the Claude key, set up the day pack email and send a
   test.
3. **Context**: write a paragraph about yourself and add the handful of people
   and projects you talk about most. It learns the rest.

## Building from a Mac

```sh
cd Earshot
brew install xcodegen
xcodegen generate
open Earshot.xcodeproj
```

Set `BASE_BUNDLE_ID` in `project.yml` and pick your Team under Signing &
Capabilities. Needs Xcode 26. The microphone and transcription need a real
iPhone; `-demo` as a launch argument shows a sample day in the simulator.

## Project layout

```
App/      App entry point and icon
Shared/   Compiled into both apps: the voice gate, the recorder, phone-watch messages
Core/     Data model, on-device transcription, Claude notes, context book,
          day pack layout, email, the pipeline that ties them together
UI/       SwiftUI screens (Today, Days, Context, Settings)
Watch/    Apple Watch app
Tests/    Unit tests for the voice gate, conversation grouping, context book and day pack
Tools/    make_icon.py
```
