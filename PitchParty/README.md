# Pitch Party

A karaoke game for Apple TV where the singing is scored. The lyrics and the
notes scroll across the TV, each singer holds an iPhone as their microphone,
and the closer you are to the tune, the more points you get.

![The singing screen: note bars with two singers' voices drawn over them, lyrics underneath and both scores](Docs/tv-sing.jpg)

There are two apps, built from this one folder:

| App | Runs on | Does |
| --- | --- | --- |
| **Pitch Party** (TV) | Apple TV, tvOS 17+ | Shows the lyrics and notes, plays the music, keeps score |
| **Pitch Party** (mic) | iPhone, iOS 17+ | Listens to your voice, works out the note and sends it to the TV |

## How to play

| Apple TV | iPhone |
| --- | --- |
| ![Song list with two singers joined](Docs/tv-lobby.jpg) ![Final scores](Docs/tv-results.jpg) | ![The microphone screen](Docs/phone-mic.jpg) |

(Pictures are from the simulator, with pretend singers.)

1. Open Pitch Party on the Apple TV.
2. Open Pitch Party on each iPhone, on the same Wi-Fi. Allow the microphone
   and local network when asked. The phone finds the TV by itself and turns
   the colour of your singer. Up to four phones can join.
3. Pick a song with the Siri Remote and sing. Hold the phone like a
   microphone, with its bottom edge near your mouth.

The bars on screen are the notes. Your voice is drawn over them in your
colour as you sing: solid on the bar when you're on the note, faded above or
below when you're off it. A gold bar is worth double. You can sing in any
octave, so the same song works for high and low voices.

A song is scored out of 10,000. **Difficulty** (on the main screen) sets how
close to the note you need to be: within two semitones on Easy, about one on
Medium, about half on Hard.

| Siri Remote | During a song |
| --- | --- |
| Left / right | Move the lyrics earlier or later, 50 ms at a time, if they're out of time with the music. Remembered for each song. |
| Play/Pause | Pause |
| Back | Stop and see the scores |

On the phone, **Ignore background sound** sets how loud a sound has to be to
count. If the phone shows notes when nobody is singing, it's hearing the TV:
slide right.

## Songs

**Built in:** five tunes everyone knows (Jingle Bells, We Wish You a Merry
Christmas, Happy Birthday, Twinkle Twinkle, Brother John). The app plays
their melody itself, so they work with nothing else set up.

**Real songs from Apple Music:** the Apple TV app plays the actual recording
from your Apple Music subscription. What it needs from you is a *chart* for
each song: a small text file with the lyrics, their timing and the melody.

- Charts use the **UltraStar** format (`.txt`), the common format for karaoke
  games of this kind. Song charts made by its community are easy to find.
- On the iPhone, save the `.txt` files to the Files app, then open Pitch
  Party → **Songs** → **Add song charts**.
- The phone sends its charts to the Apple TV each time it connects. They
  show up under "From your iPhone".
- Choosing one offers **Apple Music** (the real song) or the **guide melody**
  (just the tune, no subscription needed).

The app finds the song on Apple Music from the chart's title and artist. A
chart is timed against one particular recording, so if Apple Music's version
starts a little earlier or later, use left/right on the remote to line the
lyrics up. Only the first singer's part of a duet chart is used.

### Why not Apple Music's own lyrics and Sing mode?

Apple doesn't let other apps read its time-synced lyrics, use its
vocal-lowering Sing feature, or analyse the audio of its songs. And scoring
needs to know which note each syllable is sung on, which Apple Music doesn't
have in any form. So the music comes from Apple Music, and the lyrics and
notes come from the chart.

### Why iPhones, not Bluetooth microphones?

An Apple TV won't take sound in from a Bluetooth microphone, and Bluetooth
adds a delay that makes scoring unfair. The phone works out the note on the
spot and sends just that, time-stamped, so the network adds no delay to the
scoring. Your voice itself never leaves the phone, which also means it
doesn't come out of the TV speakers.

## TestFlight from GitHub (no Mac needed)

This works like the other apps in this repo and reuses the same App Store
Connect API key. The two apps share one bundle ID, so they sit under one app
in App Store Connect.

1. **Register the bundle ID** on [developer.apple.com](https://developer.apple.com/account/resources/identifiers/list):
   Identifiers → **+** → App IDs → App → bundle ID
   `com.tristanlovell.pitchparty`. On the **App Services** tab tick
   **MusicKit**. (Without it, the built-in songs and guide melody still work
   but Apple Music won't play.)
2. **Create the app record** in [App Store Connect](https://appstoreconnect.apple.com/apps):
   **+ → New App**, tick both **iOS** and **tvOS**, give it a unique name and
   choose that bundle ID.
3. Start an upload: **Actions → Pitch Party TestFlight → Run workflow** once
   the workflow is on the default branch. Before that, any push that changes
   the file `PitchParty/TESTFLIGHT` starts one. It uploads the Apple TV app,
   then the iPhone app.
4. When Apple has processed them, add yourself as an internal tester, then
   install from the **TestFlight** app on the Apple TV and on each iPhone.

To use a different bundle ID, set the repository variable
`PITCHPARTY_BUNDLE_ID`.

## Building it on a Mac

```sh
brew install xcodegen
cd PitchParty
xcodegen generate
open PitchParty.xcodeproj
```

Run the **PitchPartyTV** scheme on an Apple TV and the **PitchParty** scheme
on an iPhone. The simulators can show the screens, but Apple Music and the
microphone need real devices.

The chart reader, pitch detector and scoring are plain Swift and have tests:

```sh
swift test
```

## Changing things

| To change… | Edit |
| --- | --- |
| Built-in songs | `Tools/make_songs.py`, then run it to rebuild `Songs/` |
| How singing is scored, difficulty levels | `Core/Scoring.swift` |
| How the note is worked out from the sound | `Core/Pitch.swift` |
| The sound of the guide melody | `Core/GuideSynth.swift` |
| The singing screen | `TV/SingView.swift` |
| What the phones and the TV say to each other | `Core/Messages.swift` |
| Icons and Top Shelf image | `Tools/make_icons.py`, then run it |

## Project layout

```
Core/     Charts, pitch detection, scoring, messages, synth (plain Swift, both apps)
Shared/   Singer colours (both apps)
TV/       The Apple TV app
Phone/    The iPhone microphone app
Songs/    Built-in song charts
Tests/    Unit tests for Core
Tools/    Scripts that build the songs and icons
```

## Notes

- The built-in tunes are all in the public domain.
- Charts for commercial songs contain their lyrics, which belong to the
  songs' publishers. Using them at home is one thing; the app would need
  licensed lyrics before it could go on the App Store.
