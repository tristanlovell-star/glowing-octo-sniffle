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
close to the note you need to be in songs with note scoring: within two semitones on Easy, about one on
Medium, about half on Hard.

![Versus: the line is in the colour of the singer whose turn it is, with the next singer named underneath](Docs/tv-versus.jpg)

**Mode** (also on the main screen) chooses how a song is shared out:

| Mode | How it works |
| --- | --- |
| **Sing together** | Everyone sings every line and is scored on all of it. |
| **Versus** | Singers take turns, one line each. The TV shows whose line it is in their colour and names who's next; each phone says "Your turn" or "Wait for your turn". Only the singer whose line it is scores, and each score is out of 10,000 for their own lines, so it's fair even if one singer gets longer lines. With one singer it plays like Sing together. |

| Siri Remote | During a song |
| --- | --- |
| Left / right | Move the lyrics earlier or later, 50 ms at a time, if they're out of time with the music. Remembered for each song. |
| Up / down | The same in half-second steps, for when the lyrics are a long way out. |
| Play/Pause | Pause |
| Back | Stop and see the scores |

On the phone, **Ignore background sound** sets how loud a sound has to be to
count. If the phone shows notes when nobody is singing, it's hearing the TV:
slide right.

## Songs

**Built in:** five tunes everyone knows (Jingle Bells, We Wish You a Merry
Christmas, Happy Birthday, Twinkle Twinkle, Brother John). The app plays
their melody itself, so they work with nothing else set up.

**Any song from Apple Music:** choose **Choose from Apple Music** on the main
screen, then search, browse the top songs or open one of your playlists. The
Apple TV plays the real recording from your Apple Music subscription.

What happens next depends on what the app can find for that song:

| The app has… | You get |
| --- | --- |
| Time-stamped lyrics only (most songs) | **Sing-along:** each line lights up at the moment it's sung in the recording and stays until the next one, and you score for singing while it's up. Your voice is drawn rising and falling as you sing, but there are no note bars to aim for: the app has no melody for the song, so any note counts. |
| A note chart from your iPhone | **Note scoring:** the full game, with a bar for every note, as in the built-in songs. These songs are marked "Note scoring" in the list. |
| Neither | A message saying the song can't be sung yet. Another version of the same song often works. |

The lyrics come from [LRCLIB](https://lrclib.net), a free community lyrics
database: the Apple TV sends it the song's title, artist, album and length,
and nothing else. Each song is looked up once and then kept on the Apple TV. If the words are out of time with the music, left/right on
the remote moves them.

### Guests (no app needed)

Friends who don't have the app can still sing. The main screen on the Apple
TV shows a QR code: a guest scans it with their phone's camera, types a
name, allows the microphone, and their browser becomes a microphone. It
works on iPhone and Android, and they take one of the four singer places
like anyone else.

- A web page can't talk to the Apple TV directly, so the page and the Apple
  TV meet at a small relay on the internet (the same fly.io server as the
  family install page, in `Server/relay.js`). Only names, the notes sung and
  scores pass through it; the sound never leaves the phone. Nothing is
  stored.
- Guests need an internet connection, but not your Wi-Fi password.
- Each Apple TV has its own six-character code, which is what the QR code
  carries. Anyone with it can join while the app is open.
- Guests can't load charts or play their voice through the TV; those stay
  with the iPhone app.

### Hearing yourselves

Each iPhone has a **My voice through the TV** slider (off to start with).
Slide it right and that singer's voice is played through the TV's speakers
along with the music, as loud as their own slider says. The voice arrives a
moment late, like an echo, because it travels over Wi-Fi and through the TV:
keep it low. If it squeals, turn it down or step back from the TV.

### The song list

The main screen lists **Sung most here** first (the charts sung most often
on this Apple TV), then **Popular on Apple Music now** (your charts that are
in Apple Music's current top songs), then the built-in songs and every chart
in alphabetical order.

If a chart plays the wrong recording (a live version, a cover, a different
song with the same name), choose **Wrong song playing? Choose the
recording** when picking it, or **Wrong song?** on the results screen. Pick
the right one from Apple Music's list and it's remembered for that song.

### Keep this tune

After a sing-along song, the results screen offers **Keep this tune**. Pick
whoever sang it best and the notes they sang become the song's bars: from
then on, picking that song from Apple Music gives full note scoring against
their version. In versus mode everyone's turns are joined into one tune.

- The bars are only as right as the singing they came from. Lines nobody
  sang keep their words but aren't scored.
- The tune is saved on the Apple TV and on every iPhone connected at the
  time (the Apple TV's own storage isn't permanent). It shows in the
  phone's **Charts** tab as "tune sung by …"; delete it there to go back to
  sing-along and teach it again.

### Note charts (optional)

A chart is a small text file with a song's lyrics, timing and melody, in the
**UltraStar** format (`.txt`), the common format for karaoke games of this
kind. Song charts made by its community are easy to find.

- On the iPhone, save the `.txt` files to the Files app, then open Pitch
  Party → **Charts** → **Add charts or a whole folder**.
- To load a big collection in one go, pick its top folder: every chart
  inside it, at any depth, is added. Other files (music, pictures) are
  ignored, and thousands of charts are fine.
- Each time the phone connects, the Apple TV asks for any charts it doesn't
  have yet.
- Pick the song from Apple Music as usual and the chart is used
  automatically. Charts are also listed on the main screen, where each can be
  sung with Apple Music or with the **guide melody** (just the tune, no
  subscription needed).

A chart is timed against whatever copy of the song its author had, which
can start seconds earlier or later than Apple Music's. The first time a
chart is sung with a recording, the app looks up time-stamped lyrics for
that exact recording, compares where each line falls, and shifts the chart
to fit. That gets it to within a few tenths of a second; left/right on the
remote fine-tunes from there (up/down for half-second steps, up to 30
seconds either way), and the result is remembered. Songs with no
time-stamped lyrics for that recording are left as they are. Only the first singer's part of a duet chart is used.

### Why not Apple Music's own lyrics and Sing mode?

Apple doesn't let other apps read its time-synced lyrics, use its
vocal-lowering Sing feature, or analyse the audio of its songs. And scoring
notes needs to know which note each syllable is sung on, which Apple Music
doesn't have in any form. So the music comes from Apple Music, the words from
LRCLIB, and the notes, where there are any, from a chart.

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

## Installing on a child's iPhone (no TestFlight)

Apple doesn't allow TestFlight for children under 13, so the iPhone app has a
second route, the same one Spotter uses: the **Pitch Party Install** workflow
builds the app for direct install and publishes it on a small
[fly.io](https://fly.io) page. On the child's iPhone, open the page's
`/install` address in Safari, type the family code, and tap Install.

It reuses Spotter's repository secrets, so there is nothing new to set up:
`FLY_API_TOKEN`, `SPOTTER_FAMILY_CODE` (the family code) and `SPOTTER_DEVICES`
(the list of phones, one per line as `Name=identifier`). A phone has to be in
that list before the build is made, so to add a phone, add it to the secret
and publish again.

To publish, bump the number in `PitchParty/INSTALL` and push (or run the
workflow from the Actions tab once it's on the default branch). The run's
summary shows the install page's address. Directly installed builds work for
a year; publish again before then.

The Apple TV app isn't part of this: it stays on TestFlight, installed from
your own account on the family Apple TV.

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
| The Apple Music screen | `TV/AppleMusicView.swift` |
| Where lyrics come from, and how they become a sing-along | `TV/LyricsService.swift`, `Core/Lyrics.swift` |
| What the phones and the TV say to each other | `Core/Messages.swift` |
| The kids' install page | `Server/server.js` |
| Icons and Top Shelf image | `Tools/make_icons.py`, then run it |

## Project layout

```
Core/     Charts, pitch detection, scoring, messages, synth (plain Swift, both apps)
Shared/   Singer colours (both apps)
TV/       The Apple TV app
Phone/    The iPhone microphone app
Server/   The install page for phones that can't use TestFlight
Songs/    Built-in song charts
Tests/    Unit tests for Core
Tools/    Scripts that build the songs and icons
```

## Notes

- The built-in tunes are all in the public domain.
- Lyrics, whether from LRCLIB or inside a chart, belong to the songs'
  publishers. Using them at home is one thing; the app would need licensed
  lyrics before it could go on the App Store.
