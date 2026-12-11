# Security Policy

## What Rozmova keeps on your Mac

By design, call recordings, separate audio tracks, transcripts, voice prints and
statistics stay in folders on your Mac (Documents/Calls by default for media;
`~/Library/Application Support/Rozmova/` for History, Raw tracks and People).
They are not uploaded for transcription when you use the default **Parakeet**
engine (on-device via FluidAudio / Neural Engine).

## What can leave the Mac

Only when you turn the feature on and provide credentials:

| Feature | Destination | What is sent |
|---------|-------------|--------------|
| Transcription with **Groq** | `api.groq.com` | Audio chunks of the call |
| Call report (**Anthropic / xAI / OpenAI / custom**) | The provider you chose (or your own OpenAI-compatible server) | The **transcript text** (and participant labels). Audio is not sent. |
| Call report (**Apple on this Mac**) | Nowhere (on-device Foundation Models) | Transcript stays on the Mac |
| “Ask your calls” with a **cloud** provider | Same as that provider | Only the **selected passages**, not the whole archive |
| “Ask your calls” with **Apple** | Nowhere | Local model only |
| Add tasks to **Reminders** | Nowhere (EventKit on device) | Nothing leaves the Mac |
| Update check | `api.github.com` | App version check; download of the release DMG if you install an update |
| First Parakeet run | FluidAudio’s model download URL | Model weights (~0.6 GB), once, cached locally |

A downloaded update is installed only if it is intact and signed with the author's release
certificate (pinned in `AppDelegate.swift`). A fork that publishes its own releases puts its own
certificate there.

API keys are stored encrypted in the macOS Keychain (`service` `com.slava.rozmova.keys`), not in
project files. They are written and read through Apple's `/usr/bin/security`, so that macOS does not
ask for the keychain password after every update (Rozmova has no Apple Team ID, and an item made by
the app itself would be tied to one exact build). The trade-off: another program running under your
user account could ask the same tool for the key. Never commit keys, `.env` files or Keychain dumps.

Calendar access (optional) reads EventKit locally for meeting titles and
meeting reminders; event data is not sent to Rozmova servers (there are none).
Reminders access is requested only when you choose “Add tasks to Reminders”.

## Supported versions

Security fixes are applied on the `next` development branch and shipped in
GitHub Releases from `main`. Please use the latest release when reporting
issues.

## Reporting a vulnerability

Please **do not** open a public GitHub issue for security problems.

1. Prefer a [private GitHub security advisory](https://github.com/slavashootit/rozmova/security/advisories/new) on this repository, or
2. Contact the maintainer privately via GitHub ([@slavashootit](https://github.com/slavashootit)).

Include steps to reproduce, affected version, and impact (e.g. unexpected
network traffic, Keychain misuse, path traversal in recording folders). You
should hear back within a reasonable time; please allow a few days before
follow-up.

## Permissions the app asks for

- **Microphone** — your side of the call  
- **System Audio Recording Only** (under Screen & System Audio Recording) — the other side when
  recording audio only (Core Audio process tap, macOS 14.2+); does not capture the screen  
- **Screen & System Audio Recording** — only when you also record the screen (ScreenCaptureKit)  
- **Notifications** — “recording saved”, transcript ready, update available  
- **Calendar** (optional) — name calls from meetings, remind before online events  
- **Reminders** (optional) — only when adding tasks from a call report  

Changing a permission in System Settings usually requires relaunching Rozmova.
