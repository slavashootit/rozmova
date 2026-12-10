# Architecture

Rozmova is a single macOS menu-bar application built with Swift Package Manager.
Runtime code lives in the **`RozmovaCore`** library (`Sources/Rozmova`); the
**`Rozmova`** executable (`Sources/RozmovaExec`) only starts AppKit.

Dependency: [FluidAudio](https://github.com/FluidInference/FluidAudio) 0.17.7
(NVIDIA Parakeet ASR + offline speaker diarization on the Neural Engine).
Platform: macOS 14+, Apple Silicon.

## High-level flow

```
Core Audio (which processes hold the mic)
        │
        ▼
 CallDetector ──► prompt / auto ──► RecordingSession
                                      │
                 ┌────────────────────┼────────────────────┐
                 ▼                    ▼                    ▼
           MicRecorder     ProcessTapCapture          SystemCapture
           → TrackWriter   (audio-only, 14.2+)        (screen on) /
           .raw/mic.m4a    or SystemCapture           ScreenWriter
                           → .raw/system.m4a
                                      │
                                      ▼ stop
                                   Mixdown
                              Call_….m4a (+ .mp4)
                                      │
                                      ▼
                                   Pipeline
              Transcriber (mic = «Я» / Me, system = others)
              Voices (diarization) → People.recognize
              segments.json + transcript .txt
                                      │
                    ┌─────────────────┴─────────────────┐
                    ▼                                   ▼
               CallLibrary                         Analyst (optional)
               “My calls” UI                    analysis.md via API
```

## Modules

| Area | Types / files |
|------|----------------|
| Menu bar / lifecycle | `AppDelegate`, `HotKey`, `CallPrompt`, `DockPresence`, `Notifier`, `Updater` |
| Call detection | `CallDetector`, `MicUsers`, `KnownApps` |
| Recording | `RecordingSession`, `MicRecorder`, `ProcessTapCapture` (audio-only), `SystemCapture` (screen), `TrackWriter`, `Mixdown` |
| Post-call | `Pipeline`, `Transcriber`, `Parakeet`, `Groq`, `Voices`, `Transcript` |
| Speaker memory | `People`, `VoiceBook` → `People/people.json` |
| Library UI | `CallLibrary`, `Cabinet`, `CalendarView`, `Stats` / `Overview` |
| Call report | `AIProvider`, `Claude`, `OpenAICompatible`, `Analyst` |
| Paths / prefs | `Layout`, `SessionMeta`, `Prefs`, `Migration`, `Cleanup` |
| UI strings | `L10n`, `tr()`, `Labels` |

## On-disk layout (one call name, e.g. `Call_2026-10-11_21-15`)

| Location | Contents |
|----------|----------|
| `Prefs.recordingsFolder/Call_…/` | Combined `.m4a`, optional `.mp4` |
| `~/Library/Application Support/Rozmova/History/Call_…/` | `meta.json`, `segments.json`, `voices.json`, transcript `.txt`, optional `analysis.md` |
| `…/Raw/Call_…/` | `mic.m4a`, `system.m4a`, silent `screen.mp4` until mixdown; cleaned after `cleanupDays` (default 14) |
| `…/People/people.json` | Named speakers’ voice samples across calls |

`ROZMOVA_HOME=/path` redirects Application Support (and demo calendar) for development.

## Processing queue

`AppDelegate` runs transcription/report jobs **one at a time** (`processing` task chain):
Parakeet already saturates the Neural Engine. Failures surface as user notifications.

## Privacy boundary

- Default transcription: on-device (Parakeet).  
- Optional Groq: audio chunks to Groq.  
- Optional call report: **transcript text only** to the chosen AI provider.  
- See [SECURITY.md](../SECURITY.md).

## Tests

Pure logic is covered by `LogicSuite` (`swift run RozmovaLogicTests` or `swift test`).
Recording / ScreenCaptureKit / live calls are not automated.
