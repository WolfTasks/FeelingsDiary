---
name: run-feelingsdiary
description: Build, install, start and drive the FeelingsDiary Android app in an emulator. Use when asked to run or launch the app, start the emulator, take a screenshot of the app or its launcher icon, tap through a screen, check a UI change in the real app, or run the tests.
---

FeelingsDiary is a single-module Android app; an agent drives it on the `FeelingsDiary_API37` emulator through
`.claude/skills/run-feelingsdiary/driver.sh` (adb + uiautomator: launch, screenshot, list tappable texts, tap, type).

Host: **Windows 11, Git Bash** (that's where this was verified). Run everything from the repo root (or a
worktree root). Paths below are relative to it.

## Prerequisites

- Android SDK at `sdk.dir` from `local.properties` (in a fresh worktree: copy `local.properties` from the main checkout).
- JDK 21 with `jlink` – `scripts/select-jdk.sh` finds it (`C:/Program Files/Eclipse Adoptium/jdk-21*`).
- Hardware acceleration: `setup` prints `accel` if WHPX works.
- `python` (stdlib only) and `curl` on PATH.

## Setup (once per machine)

```bash
.claude/skills/run-feelingsdiary/driver.sh setup
```

Installs what is missing: SDK `cmdline-tools` (latest, sha1-checked), the system image
`android-37.0/google_apis/x86_64` (≈1.5 GB download, 5.3 GB on disk, a few minutes) and the AVD
`FeelingsDiary_API37` (Pixel 8), and patches the AVD so `/data` persists (see Gotchas). Idempotent.

## Run (agent path)

```bash
D=.claude/skills/run-feelingsdiary/driver.sh
$D boot       # starts the emulator in the background (≈20 s), waits for boot_completed; no-op if running
$D build      # ./gradlew assembleDebug with the right JDK
$D install    # adb install -r app-debug.apk
$D launch     # starts MainActivity, waits until app text is on screen AND the frame is drawn
$D ss home    # -> build/run-shots/home.png  (then Read the PNG and look at it)
$D ui         # every visible text / content-desc with "tap X Y" for its centre
$D tap 540 2232   # e.g. "+ How are you feeling?" from the ui listing
$D text "hap"     # types into the focused field (spaces handled)
$D key KEYCODE_BACK
$D stop       # sync + power off
```

| command | what it does |
|---|---|
| `setup` | SDK tools, system image, AVD (see above) |
| `boot` / `stop` | start emulator in background / sync and kill it |
| `build` / `install` / `launch` | assembleDebug / install APK / start app and wait for a drawn frame |
| `ss <name>` | screenshot to `build/run-shots/<name>.png` (path printed) |
| `ui` | uiautomator dump: `'text' 'content-desc' tap X Y` per element |
| `tap X Y`, `text S`, `key KEYCODE_…` | input |
| `home`, `drawer` | home screen / swipe up to the app drawer (launcher icon check) |
| `logcat` | last 50 log lines of the app process |

Typical flow for a UI change: `boot`, `build`, `install`, `launch`, `ui`, `tap …`, `ss …`, read the screenshot.
Coordinates are device pixels (1080×2400); a screenshot you Read is shown scaled, so take tap targets from `ui`, not from the image.

Screens: first start shows the onboarding ("Welcome" … "Let's start"); after it, "My history" with
"+ How are you feeling?" at the bottom, which opens the entry screen (feeling chips, search, people count, Save).

Launcher icon / themed icon: `$D drawer` + `ss`; themed icons are switched in the system app
"Wallpaper & style" → Icons → **Minimal** → Apply (`adb shell am start -a android.intent.action.SET_WALLPAPER
-p com.google.android.apps.wallpaper`, then `ui`/`tap`). They only apply to home screen and dock, never to the drawer.

## Run (human path)

Android Studio: Device Manager → `FeelingsDiary_API37` → Run `app`. Or `$D boot` (window opens) and
`$D install && $D launch`.

## Test

```bash
source scripts/select-jdk.sh && ./gradlew ktlintCheck testDebugUnitTest assembleDebug lintDebug
```

416 unit tests (JUnit/Robolectric, no emulator needed), ≈3 min cold, ≈1 min warm; lint should report 0 results
(`app/build/reports/lint-results-debug.sarif`).

## Gotchas

- **App vanishes after every emulator restart** – `avdmanager` from cmdline-tools 23 writes
  `disk.dataPartition.path=<temp>` into the AVD's `config.ini`, so `/data` is a temp file. `setup` deletes that line.
- **Fresh install lost although `/data` persists** – `emu kill` is a hard power-off; without `adb shell sync`
  first, the guest's pending writes are gone. `stop` syncs first – don't kill the emulator any other way.
- **Quickboot restores `/data` too** – `boot` uses `-no-snapshot` (true cold boot, ≈20 s with WHPX).
- **Blank dark screenshot right after launch** – uiautomator already lists the app's texts several seconds
  before the first frame is drawn after a cold boot, and right after boot the launcher can come up *after*
  `am start` and cover the app. `launch` re-starts the activity until it has focus and polls until the
  screenshot is not one flat colour. Don't replace it with a bare `am start` + `screencap`.
- **Two emulators running** (e.g. a `Pixel_9_API_37` from Android Studio) – plain `adb shell` then fails with
  "more than one device". The driver picks the serial whose `emu avd name` is `FeelingsDiary_API37`
  (override with `AVD=<name>`).
- **Git Bash path mangling** – `/sdcard/ui.xml` became `C:/Program Files/Git/sdcard/ui.xml`; the driver sets
  `MSYS_NO_PATHCONV=1`, which in turn means native tools need Windows paths (`cygpath -m` for temp dirs).
- **`sdkmanager` is deprecated** – it forwards to the new `android` CLI (`cmdline-tools/latest/bin/android.exe`,
  downloaded on first call); the driver calls `android --no-metrics sdk install …` directly.
- **`python -I` ignores `PYTHONIOENCODING`** – emoji in UI texts ("👥 People") crashed `ui` on the cp1252
  console; it uses `python -I -X utf8`.

## Troubleshooting

- **`Error: Activity class {com.wolf.feelingsdiary/...MainActivity} does not exist`** / `✗ … not installed`:
  the app is not on the emulator (see first two gotchas). `$D install`, then `$D launch`.
- **`curl: (23) client returned ERROR on write`** during `setup`: a `/tmp/...` path given to native curl under
  `MSYS_NO_PATHCONV=1` – fixed in the driver via `cygpath -m`.
- **`setup` re-downloads cmdline-tools although present**: `[ -x x.bat ]` is false in Git Bash; the driver tests with `-f`.
- **`✗ Emulator FeelingsDiary_API37 not running`**: `$D boot`; if boot times out, read `build/emulator.log`.
