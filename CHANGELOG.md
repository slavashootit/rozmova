# Changelog

All notable releases of Rozmova. Versions match Git tags (`v*`) on `main`.
Dates are taken from the tagged commits.

## [Unreleased]

## [0.16.1] — 2026-12-14

- Your voice keeps recording when headphones run flat or disconnect mid-call: the microphone capture is rebuilt on the new device, and if the input stalls or turns into pure silence it moves to the Mac's built-in microphone

## [0.16.0] — 2026-12-12

- New look: dark theme, violet accent, two-bubble icon and menu bar signs, sectioned settings that never show API keys
- Call page with its own player and talk track; Overview period switch; Calendar and People redesigned

- Site: the app's dark violet look and fonts, new screenshots (call page, report, Ask your calls), report models and signed updates described
- Updates are installed only when the release is signed with the author's certificate; ad-hoc, unsigned,
  foreign or changed files are refused and removed
- A failed update check is no longer silent: the menu and Settings say why and offer to try again
- Updates no longer make macOS ask again for permissions or the keychain password: releases are signed
  with one permanent certificate, and API keys are kept through `/usr/bin/security`. Keys saved by
  0.15.0 are copied over after one last permission
- Fixed: the app no longer freezes or loses the transcript while macOS shows a permission or password window
- My Calls: the answer sits in a reading column, citations are numbers that point at the source, and a follow-up can be asked from that page
- Bookmarks that are close in time share one row with the words said there; the transcript scrolls under the call header
- Test suite (`LogicSuite`) and `RozmovaCore` library extract for contributors
- Forget voice samples when a call is fully deleted
- Notify when the microphone fails to restart mid-call
- Clearer Groq “missing key” hint (Settings → Speech)
- Open-source hygiene docs (CONTRIBUTING, SECURITY, CoC, templates, architecture)
- `scripts/list-ui-strings.swift` to export `tr()` pairs for translators
- VoiceOver label on the menu-bar status item matches the menu status line
- Audio-only recordings capture the call app via Core Audio process taps (macOS 14.2+), using
  System Audio Recording Only instead of full screen permission; screen+audio still uses ScreenCaptureKit
- Notify when a track lost audio during write/convert; harden quit during start; reload History off the main actor
- Important-moment bookmarks (⌃⌥M) with transcript highlights and AI report attention
- Export a call as Markdown, SRT, VTT or TXT from Actions
- Optional on-device call report via Apple Foundation Models (macOS 26+); Ukrainian not yet supported by the model
- Add extracted tasks to macOS Reminders (list “Rozmova”)
- “Ask your calls” retrieval + optional model answer with source links
- First-run setup wizard (permissions + 5-second level check)
- Long subtitle turns split into several SRT/VTT cues (no dropped text; VTT escapes `&`/`</>`/`-->`)
- First-run check uses live mic and system peaks; closing the wizard or having existing recordings marks setup done
- Reminders due dates stay on the chosen calendar day; EventKit work stays off the main thread; sheet lets you add/edit due dates by hand
- On-device Apple reports chunk and merge long calls; Ask your calls packs passages into the context budget
- Mark-moment shortcut (⌃⌥M) registers only while recording; Settings names both shortcuts
- “Open System Settings” for Apple Intelligence opens the Siri / Apple Intelligence pane

## [0.15.0] — 2026-12-10

- Choice of AI provider for the call report: Anthropic (default), xAI Grok, OpenAI, or a custom OpenAI-compatible server
- Site: current features and roadmap in both languages; neutral AI model wording

## [0.14.0] — 2026-12-10

- English interface and English site
- Shorter call-report prompt (topics, who does what, open questions)
- English README

## [0.13.0] — 2026-12-01

- Call report written by Claude (transcript only; audio stays local)
- Cleaner Ukrainian transcripts; Ukrainian transcription by default

## [0.12.3] — 2026-11-20

- Readable recording indicator and timer in the menu bar

## [0.12.2] — 2026-11-20

- One-click self-update from GitHub Releases

## [0.12.1] — 2026-11-20

- Dock icon while a window is open; Cmd+W closes the window

## [0.12.0] — 2026-11-17

- People page and voice memory across calls (sure / maybe / unknown)
- Overview, calendar, search, capture source, copy transcript
- New icon and menu bar states; demo data folder for development
- Site, README and release notes refresh

## [0.11.0] — 2026-10-11

- Voices across calls, online meeting helpers, global shortcut, update checks
- Search and capture-source options
- Site / README / release notes

## [0.10.0] — 2026-10-11

- Calendar of calls with macOS Calendar meetings
- Site calendar section; README and release notes

## [0.9.0] — 2026-10-11

- First public line: call recorder for macOS with local transcription and statistics
- Website on GitHub Pages and one-line install

[Unreleased]: https://github.com/slavashootit/rozmova/compare/v0.15.0...HEAD
[0.15.0]: https://github.com/slavashootit/rozmova/compare/v0.14.0...v0.15.0
[0.14.0]: https://github.com/slavashootit/rozmova/compare/v0.13.0...v0.14.0
[0.13.0]: https://github.com/slavashootit/rozmova/compare/v0.12.3...v0.13.0
[0.12.3]: https://github.com/slavashootit/rozmova/compare/v0.12.2...v0.12.3
[0.12.2]: https://github.com/slavashootit/rozmova/compare/v0.12.1...v0.12.2
[0.12.1]: https://github.com/slavashootit/rozmova/compare/v0.12.0...v0.12.1
[0.12.0]: https://github.com/slavashootit/rozmova/compare/v0.11.0...v0.12.0
[0.11.0]: https://github.com/slavashootit/rozmova/compare/v0.10.0...v0.11.0
[0.10.0]: https://github.com/slavashootit/rozmova/compare/v0.9.0...v0.10.0
[0.9.0]: https://github.com/slavashootit/rozmova/releases/tag/v0.9.0
