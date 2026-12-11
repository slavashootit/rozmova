# Contributing to Rozmova

Thanks for helping. Rozmova is a small macOS menu-bar app (Swift / SwiftUI / AppKit,
Swift Package Manager). Keep changes focused; product defaults that already shipped
(default transcription language `uk`, local-first privacy, call-detection behaviour,
call-report prompt wording, site look) should not be redesigned in a drive-by PR —
open an issue first if you want to discuss them.

## Development branch

- Day-to-day work: **`next`**
- Releases: tagged on **`main`** (`v*`)
- Open PRs against `next` unless the maintainer asks otherwise

## Build and run

Requirements: macOS 14+, Apple Silicon, Xcode or Command Line Tools with a recent Swift.

```bash
git clone https://github.com/slavashootit/rozmova.git
cd rozmova
swift build
```

For a debug `.app` in `~/Applications` (quits a running Rozmova — don’t use while
recording):

```bash
./build.sh
```

Release DMG packaging (CI does this on tags):

```bash
./scripts/package.sh
```

### Tests

```bash
# Works with Command Line Tools only (no full Xcode):
swift run RozmovaLogicTests

# Needs the XCTest framework (full Xcode / CI):
swift test
```

CI also runs `swift build -c release --product Rozmova`.

### Demo / isolated data

```bash
ROZMOVA_HOME=/tmp/rozmova-demo open -a Rozmova
# or after build.sh, launch the installed app with that env
```

Useful flags: `--demo-prompt`, `--process Call_YYYY-MM-DD_HH-mm`.

Logs: `log stream --predicate 'subsystem == "com.slava.rozmova"'`.

## Layout of the code

| Path | Role |
|------|------|
| `Sources/Rozmova/` | App logic (`RozmovaCore` library) |
| `Sources/RozmovaExec/` | `@main` entry |
| `Tests/` | LogicSuite + XCTest wrapper |
| `docs/` | GitHub Pages site |
| `Package.swift` | SPM: FluidAudio 0.17.7 only — **ask before adding dependencies** |

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the detection → record →
transcribe → library flow.

## Code style

- Match the surrounding file: clear English comments, short types, no drive-by renames
- User-visible strings go through `tr("українською", "English")` in **both** languages
  (see `L10n.swift`). Ukrainian should sound natural (no Russianisms, no literal calques)
- Prefer small commits with imperative messages (`Fix …`, `Add …`), like existing history
- Do not read or commit secrets (`~/.config/keys`, Keychain, `.env`)

## Adding a UI language

The UI is not Localizable.strings — every string is an inline `tr(uk, en)` call.

Today only **Ukrainian** and **English** are wired (`L10n.Choice` + `Prefs` / Settings).
To add another language (e.g. Polish):

1. Extend `L10n` / `tr` (or introduce a third argument / table) so every call site can
   resolve the new language — **do not machine-translate hundreds of strings in a PR
   without a native speaker review**
2. Add the language to Settings → Interface language
3. Update `Labels` helpers if stored Ukrainian labels need display mapping
4. Run `swift run RozmovaLogicTests` (includes a scan that `tr("…", "…")` literals are
   non-empty)
5. Export the current uk/en pairs for translators:

   ```bash
   swift scripts/list-ui-strings.swift           # counts + warnings
   swift scripts/list-ui-strings.swift --tsv > ui-strings.tsv
   ```

A practical approach: open an issue listing the language, then a PR that only adds the
plumbing + a few sample strings, with translations completed by a speaker.
**Do not commit machine translations of a whole new language without a native review.**

Transcription languages (Parakeet) are separate from UI language — see Settings → Speech.

## Pull requests

- One topic per PR when possible  
- Describe what you changed and how you verified it (`swift build` / `swift run RozmovaLogicTests`)  
- Do not run packaging against a live recording session on someone else’s machine  
- Fill in the PR template checklist  

## Code of conduct

By participating you agree to the [Code of Conduct](CODE_OF_CONDUCT.md).
