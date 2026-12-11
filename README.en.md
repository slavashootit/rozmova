<div align="center">

<img src="docs/icon.png" width="128" alt="Rozmova">

# Rozmova

**Records calls from any app on your Mac and transcribes them right on the device.**<br>
No bot joining the call, no minute limits, no subscription.

**[slavashootit.github.io/rozmova](https://slavashootit.github.io/rozmova/en/)** · [Українською](README.md)

[![Download](https://img.shields.io/github/v/release/slavashootit/rozmova?label=Download&style=for-the-badge&color=14a37d)](https://github.com/slavashootit/rozmova/releases/latest)

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-M1%2B-black)
![License MIT](https://img.shields.io/badge/license-MIT-blue)

<img src="docs/img/en/overview.webp" alt="Rozmova: overview of your calls" width="900">

</div>

> The interface is available in English and Ukrainian (Settings → Interface language). Transcription works for 25 European languages, English included.

## Why

Meeting note-takers like Read.ai or Otter usually add a bot to the call, support a handful of
popular platforms, cap free minutes and ask for a monthly fee. Rozmova works differently. It
lives in the menu bar, notices a call in **any** app (Zoom, Google Meet in a browser, Telegram,
Slack, FaceTime, WhatsApp, Discord, Teams…), records you and the other side, then transcribes the
conversation on your Mac. Recordings and transcripts never leave it.

## What it does

- **Notices calls on its own.** When an app opens the microphone for a call, a small "Record?"
  panel slides in at the top right without stealing focus. ⌃⌥R starts or stops recording from
  anywhere. Dictation apps (Superwhisper, MacWhisper, Wispr Flow) are not treated as calls.
- **Records both sides separately.** Your microphone and system audio go to separate tracks, so
  the transcript knows exactly when you are speaking.
- **Tells other speakers apart by voice:** "Speaker 1", "Speaker 2"… You can type names and they
  go into the transcript. Rozmova learns a person's voice across calls and labels them by itself
  only when it is confident. If a voice is merely similar, it suggests the name as a button; an
  unknown voice stays unnamed. One name can't land on two people in the same call, and a speaker
  split into two voices can be merged.
- **People page:** which recordings taught the app each person's voice, rename, merge two into
  one, remove a wrong sample, all calls with that person.
- **Records the screen** if needed: 30 fps with call audio. Main display, another monitor, or just
  the Zoom or Meet window, so the other person's screen share is always captured.
- **Transcribes locally.** NVIDIA Parakeet on the Neural Engine, 25 European languages including
  Ukrainian. Free and offline. Groq is available if you prefer the cloud.
- **My calls:** every conversation in one window. Search across all transcripts jumps to the exact
  line; clicking a line plays the recording from there.
- **Stats without language models:** who talked how much, your speaking pace, questions,
  interruptions, pauses, the longest monologue, filler words. Plus weekly, monthly and yearly
  overviews.
- **Call calendar:** a month of calls by day next to events from macOS Calendar. A call made during
  an event gets its name instead of "Zoom call", and a minute before an online meeting (an event
  with a Zoom, Meet, Teams or FaceTime link) you get a reminder. Calendar is read-only.
- **Delete the recording, keep the stats.** "Delete recording" moves video and audio to the Trash,
  while the transcript, stats and participants stay and still count in the overview. Separate
  tracks are cleaned up after 2 weeks (configurable).
- **Bookmark important moments** while recording (⌃⌥M): highlighted in the transcript and flagged for the report.
- **Export** Markdown, SRT, VTT or TXT from Actions.
- **On-this-Mac report** (Apple Foundation Models, macOS 26+) — no keys, no internet — or a cloud provider you choose.
- **Tasks to Reminders** from the report / transcript.
- **Ask your calls** — retrieve passages, then answer with sources.
- **First-run wizard** for permissions and a short dual-level check.

<div align="center">

<img src="docs/img/en/overview.webp" alt="Overview: calls, hours, pace, activity" width="900">

<img src="docs/img/en/call.webp" alt="A call: player and transcript" width="900">

<img src="docs/img/en/people.webp" alt="People: voice samples for each person" width="900">

<img src="docs/img/en/stats.webp" alt="Stats for one call" width="900">

<img src="docs/img/en/calendar.webp" alt="Calendar of calls and meetings" width="900">

</div>

<sub>Screenshots use made-up calls and people.</sub>

## How it works

| What | How |
|---|---|
| Detect a call | Core Audio: which app currently holds the microphone |
| Remote audio and screen | ScreenCaptureKit |
| Your voice | AVAudioEngine, a separate track on a shared timeline |
| Transcription | [FluidAudio](https://github.com/FluidInference/FluidAudio) + NVIDIA Parakeet on the Neural Engine, or the Groq API |
| Who else is speaking | FluidAudio: pyannote + WeSpeaker + VBx, locally |
| Stats | word timestamps and counting only, no language models |

Written in Swift and SwiftUI. Menu-bar app with no Dock icon.

## Install

1. Download [**Rozmova.dmg**](https://github.com/slavashootit/rozmova/releases/latest/download/Rozmova.dmg)
   and drag **Rozmova** into **Applications**.
2. The app is not notarized by Apple, so macOS blocks the first launch. Open **System Settings →
   Privacy & Security** and click **Open Anyway**, or run:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Rozmova.app
   ```
3. Allow **Microphone**; for the other side without screen recording, allow **System Audio
   Recording Only** (under Screen & System Audio Recording — macOS asks on the first audio-only
   recording; restart after changing it). Full **Screen & System Audio Recording** is needed only
   when you also record the screen. Also allow **Notifications**, and optionally **Calendar**.

The first transcription downloads the speech model once, about 0.6 GB.

**Requires** macOS 14 or later on Apple Silicon (M1 and newer).

## Build from source

Command Line Tools (`xcode-select --install`) with Swift 6.

```bash
git clone https://github.com/slavashootit/rozmova.git
cd rozmova
./build.sh
```

`./scripts/package.sh` builds the DMG. GitHub releases are built automatically on `v*` tags.

## Honest limitations

- Rozmova records your microphone even when you are muted in the call app, so the transcript may
  contain things the other side never heard.
- Speaker separation is a guess: similar voices can merge into one.
- The main display is recorded; a presentation on a second monitor won't be in the frame.
- Transcripts are cleaner with headphones than with speakers.

**Tell people the call is being recorded.** In many countries the law requires it.

## Contributing & docs

[Contributing](CONTRIBUTING.md) · [Architecture](docs/ARCHITECTURE.md) · [Changelog](CHANGELOG.md) · [Security](SECURITY.md) · [Code of Conduct](CODE_OF_CONDUCT.md)

## License

[MIT](LICENSE) © 2026 Viacheslav Yermolenko
