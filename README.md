# Mac audio setup: EQ'd Boss Katana + dry Mac speakers

Set up on 2026-12-02 (macOS 15.8.1, eqMac 1.9.2). This file is the single home for how the setup works and how to debug it. Everyday questions are in [FAQ.md](FAQ.md).

## 1. Goal

- **Katana (headphone jack):** all system audio, with eqMac's EQ applied.
- **MacBook Pro Speakers:** the same audio at the same time, with no EQ.
- **Everything else (AirPods, normal use):** untouched.

## 2. How it works

### 2.1 Signal path

```
apps ──> "External Headphones (eqMac)"  (system output, eqMac's virtual device)
              │
              ├─> eqMac app: EQ ──> External Headphones (jack → Boss Katana)
              │
              └─> "eqMac Export" (dry, pre-EQ copy)
                        └─> DrySpeakers helper ──> MacBook Pro Speakers
```

### 2.2 Parts

- **eqMac:** stays the system output and plays the EQ'd sound to External Headphones.
- **eqMac Export:** a second device from eqMac's driver (UID `EQMOutputExport`, 2 input channels).
  - Carries the system mix before EQ and before eqMac's volume.
  - Measured with test tones: 500 Hz and 8 kHz came out at equal level, where the EQ curve would put them ~14 dB apart.
- **DrySpeakers helper:** a small background app that copies eqMac Export to the Mac speakers.
- **No Multi-Output Device is used.** See §5 for why.

### 2.3 When the helper plays

All of these must be true (checked once per second):

- The system output is eqMac's virtual device (UID `EQMOutputCapture`), i.e. eqMac is on.
- That device's name starts with "External Headphones", i.e. eqMac is feeding the jack.
- Some app is playing into eqMac, or stopped less than 5 s ago.
- "Pause speakers" in the DrySpeakers menu is not ticked.

Otherwise the helper is idle and holds no audio device open. The 5 s idle stop is confirmed in the log ("stopped" / "started" around pauses).

### 2.3.1 Microphone indicator and pausing

- **Why the orange dot shows:** eqMac Export is an input device, and macOS counts reading any input device as microphone use. The helper never opens the real microphone.
- **Access cannot be turned off:** without microphone permission macOS feeds the helper silence, so the Mac speakers go quiet.
- **Pause speakers (menu bar icon):** stops the helper reading anything and silences the Mac speakers until unticked. The icon changes to a crossed-out speaker.
  - Sticks across restarts; same as `defaults write local.dryspeakers paused -bool true`.
  - eqMac probably shows the same indicator by itself while it runs (not checked).

### 2.4 Keeping the two outputs in time

- **Problem found on day one:** the Mac speakers lagged the Katana by ~30 ms (audible echo), and the first helper let that lag wander.
- **Fix 1, fixed delay:** the helper resamples by up to ±0.3% (4-point Hermite) to hold its buffer at a set level, so the delay no longer wanders or clicks.
- **Fix 2, less buffering:** the helper asks CoreAudio for 32-frame IO buffers on both devices (was 512, then 128; each 512-frame buffer cost ~11 ms).
- **Fix 3, adjustable delay:** `delayMs` (default 10) is the helper's cushion. Change it live, no restart:
  - Menu bar: the DrySpeakers speaker icon has a slider (1–200 ms), − / + buttons for 1 ms steps, and a live buffer reading.
  - `defaults write local.dryspeakers delayMs -float 15` (range 1–500; `defaults delete local.dryspeakers delayMs` returns to 10).
  - Raise it if the speakers are early or crackle; lower it if they are late.
- **Measured on 2026-12-02** (sound arriving at the Mac's microphone, relative to eqMac Export, `tools/sync.swift`):

| Path | Delay |
|---|---|
| Katana via eqMac | 60.5–69 ms, mostly 61–64 (wanders a few ms by itself) |
| Mac speakers, drift-corrected helper before the buffer change (`delayMs` 25, 512-frame buffers) | 96 ms |
| Mac speakers, drift-corrected helper with 128-frame buffers (`delayMs` 10) | 64 ms |
| Mac speakers, current helper (32-frame buffers) | not measured yet |

- **Current helper, by calculation only:** the three 128-frame stages (6 ms less in total) became 32-frame stages, so expect ~58 ms at `delayMs` 10 and ~49 ms at the 1 ms minimum.
- **Floor:** the speakers cannot go earlier than the 1 ms minimum; the device itself reports ~3 ms (latency + safety offset) that the helper cannot remove.

- **How to re-measure:** §6.5.

### 2.5 Volume

- **Volume keys / menu bar slider / mute:** control eqMac's device, which sets the Katana level.
- **Mac speakers follow:** the helper reads that volume and mute 10 times a second and scales the speakers by volume² (50% ≈ −12 dB), with a short ramp.
  - Tested: muting silences both outputs; unmuting brings both back.
- **Balance between the two:** the MacBook Pro Speakers slider in Audio MIDI Setup.
- **Turn following off** (speakers at a fixed level again): `defaults write local.dryspeakers followVolume -bool false`.

## 3. What is installed

| Item | Location |
|---|---|
| Helper app | `~/Applications/DrySpeakers.app` (ad-hoc signed, source in `Contents/Resources/main.swift`) |
| Login item | `~/Library/LaunchAgents/local.dryspeakers.plist` (label `local.dryspeakers`, RunAtLoad + KeepAlive) |
| Helper log | `~/Library/Logs/DrySpeakers.log` |
| Source copy | `DrySpeakers-main.swift` and `DrySpeakers-Info.plist` in this folder |
| Installer | `install.sh` in this folder (§3.2) |
| eqMac prefs backup | `eqmac-prefs-backup.plist` in the local folder only (taken before any change). Not in the git repo: it contains the eqMac account details. |
| Diagnostic tools | `tools/` in this folder (§6) |

### 3.1 Other changes made to the Mac

- **Sample rate:** External Headphones changed from 44.1 kHz to 48 kHz to match the speakers.
- **Speaker volume:** MacBook Pro Speakers slider is the balance against the Katana (§2.5); set to 85% on 2026-12-02.
- **eqMac prefs (`com.bitgapp.eqmac`, key `outputDevices`):** the entry with UID `~:AMS2_StackedOutput:0` was renamed "Speakers + eqMac" and has `ignore: false`, `doAutoSelect: false`. The device itself no longer exists; the entry is harmless leftover.
- **Microphone permission:** DrySpeakers has audio-input access (needed to read eqMac Export).

### 3.2 Recreate from scratch (new Mac, or after removal)

Prerequisites:

- **macOS:** built and tested on 15.8.1 (Apple Silicon MacBook Pro, where the jack and the speakers are separate devices).
- **eqMac 1.9.2** installed, with its driver. The "eqMac Export" device must exist (`au list` shows UID `EQMOutputExport`).
- **Xcode command line tools** for `swiftc` (`xcode-select --install`).

Steps:

1. **eqMac output settings** (eqMac → output device settings):
   - External Headphones: enabled, auto-select on.
   - MacBook Pro Speakers: bypass ("ignore").
   - AirPods / Bluetooth headphones / monitors: bypass, unless you want them EQ'd.
2. **Sample rates** (Audio MIDI Setup): External Headphones and MacBook Pro Speakers both at 48 000 Hz.
3. **Speaker level** (Audio MIDI Setup): MacBook Pro Speakers around 85% to start; it is the balance against the Katana (§2.5).
4. **Helper:** run `./install.sh` in this folder.
   - Builds `~/Applications/DrySpeakers.app` from `DrySpeakers-main.swift` and `DrySpeakers-Info.plist`, signs it ad hoc, writes the login item and starts it.
   - Allow the microphone prompt for DrySpeakers.
5. **Turn eqMac on** with the Katana plugged in, play something, and check `~/Library/Logs/DrySpeakers.log` for "started: eqMac Export -> MacBook Pro Speakers".

`install.sh` has been run for real several times on this Mac (every helper change on 2026-12-02 was installed with it). It has not been tried on a clean Mac.

### 3.2a Change and rebuild the helper

- Edit `DrySpeakers-main.swift` in this folder, then run `./install.sh` again.
- Never run a second copy by hand while the login item is running: two copies double the audio on the speakers.

### 3.3 Remove everything

```sh
launchctl bootout gui/$(id -u)/local.dryspeakers
rm ~/Library/LaunchAgents/local.dryspeakers.plist
rm -r ~/Applications/DrySpeakers.app
```

eqMac then behaves as it did before. To restore its old preferences: quit eqMac, then `defaults import com.bitgapp.eqmac eqmac-prefs-backup.plist`.

### 3.4 What this folder cannot recreate

Two outside pieces the setup depends on. Neither is captured here.

- **eqMac itself must be installed separately.**
  - Needs the app and its audio driver (`/Library/Audio/Plug-Ins/HAL/eqMac.driver`), from eqmac.app.
  - Built against version 1.9.2. There is an installer at `~/Downloads/eqMac.dmg`, version not checked.
  - The EQ curve and presets live in eqMac's preferences; `eqmac-prefs-backup.plist` holds them as of 2026-12-02.
- **The setup relies on eqMac's hidden "eqMac Export" device staying un-EQ'd.**
  - The device has three modes inside the driver (none, pre-EQ, post-EQ). It is on pre-EQ today, and eqMac's UI has no control for it.
  - A future eqMac version could remove the device, rename it, or switch it to post-EQ. The Mac speakers would then go silent or get EQ'd sound.
  - Re-check after every eqMac update:
    - `au list` still shows UID `EQMOutputExport`.
    - Play a tone pair and run `rec EQMOutputExport 2.5 500 8000`. Equal levels at both frequencies mean it is still pre-EQ; a gap matching the EQ curve (~14 dB with the current curve) means it is now post-EQ.
  - Safest option: turn off eqMac's automatic updates and update by hand, testing afterwards.

## 4. Known limits and untested areas

- **Timing:** aligned to within a few ms (§2.4). The Katana path itself wanders ~±4 ms inside eqMac, which the helper cannot remove.
  - The numbers depend on eqMac's own latency; re-measure after an eqMac update or an EQ type change (§6.5).
- **Speakers still late at the 1 ms minimum:** not fixable on the speaker side. Delaying the Katana instead is designed but deferred (§8).
- **Volume keys:** the helper follows eqMac's volume and mute, so the keys move both outputs (§2.5). The gain curve (volume squared) is a guess at matching the Katana's curve; the balance may shift slightly across the range.
- **Sleep / lid close / reboot:** not tested.
- **eqMac issue #1004 (open):** the driver can crash if eqMac Export is being recorded during silence and playback then starts.
  - Reported on macOS 26.2; this Mac is on 15.8.1.
  - The helper stops reading after 5 s of silence, which should mostly avoid it.
  - If audio dies right as playback starts, suspect this first.
- **Katana vs normal headphones:** both appear as "External Headphones", so the Mac cannot tell them apart (see FAQ).
- **eqMac updates:** can break the setup; see §3.4.

## 5. Why not a Multi-Output Device

Tested on this Mac, then confirmed against the eqMac source (github.com/bitgapp/eqMac, v1.3.2, cloned locally at `../eqmac`) and the 1.9.2 binaries.

- **Wanted:** Multi-Output [MacBook Pro Speakers + eqMac] as system output, eqMac output = External Headphones.
- **With the Multi-Output marked `ignore: true` in eqMac:** eqMac switches itself off the moment that device becomes the system output. "Ignore" is a bypass for whatever the system output is.
- **With `ignore: false`:** eqMac adopts the Multi-Output as its own output and makes itself the system output again. With eqMac inside that device this is an infinite feedback loop.
  - Source: `../eqmac/native/app/Source/Application.swift` (the `.outputChanged` handler and `startPassthrough()`).
  - 1.9.2 adds "fight-back" logic that re-asserts eqMac as the system output.
- **Multi-Output [Speakers + Headphones] as eqMac's output:** works and cannot loop, but the EQ applies to both.
- **eqMac "Driverless" (tap) capture mode:** taps all audio globally, so both outputs would still be EQ'd.
- **Maintainers:** issue #762 (exclude outputs from EQ) was closed by pointing at the bypass toggle.

## 6. Debugging

### 6.1 Quick checks

```sh
tail -20 ~/Library/Logs/DrySpeakers.log            # "started: ..." / "stopped"
pgrep -x DrySpeakers | wc -l                        # must be exactly 1
launchctl print gui/$(id -u)/local.dryspeakers | grep state
pmset -g assertions | grep -i audio                 # which devices are held open
```

### 6.2 Tools in `tools/` (build with `swiftc -O <file> -o <name>`)

- **`au.swift`:** `au list` shows every device with ID, UID, sample rate, volume, and which is the default output. Also `setrate <uid> <hz>`, `setvol <uid> <0-1>`, `setdefault <uid>`, `create` / `destroy` for Multi-Output Devices.
- **`run.swift`:** `run <deviceID>...` prints whether each device is currently active (1) or idle (0).
- **`sync.swift`:** `sync <refInputUID> <micUID> <seconds>` prints how many ms later sound reaches a microphone than it appears in a digital reference, with a confidence figure (§6.5).
- **`noise.wav`:** 5 s test noise for `sync`.
- **`rec.swift`:** `rec <uid> <seconds> <freq>...` records from an input device and prints the level at each frequency. Used to prove eqMac Export is pre-EQ.

### 6.3 Symptoms

| Symptom | Likely cause | Check |
|---|---|---|
| Mac speakers silent | eqMac off, or system output is not "External Headphones (eqMac)" | `au list`, helper log |
| Mac speakers silent, eqMac on | Helper not running, or microphone permission revoked | `pgrep`, log line "audio input access: false", System Settings → Privacy → Microphone |
| Doubled / phasey sound on speakers | Two helper copies, or eqMac itself is also outputting to the speakers | `pgrep -x DrySpeakers \| wc -l` |
| Constant echo between Katana and speakers | Delay mismatch | Re-measure (§6.5), adjust `delayMs` (§2.4) |
| Crackle on the Mac speakers | `delayMs` too small for the 32-frame buffers | Raise `delayMs` a few ms |
| Everything silent, eqMac on (before the volume-follow change: Katana silent, speakers still playing) | eqMac muted (setting its volume to 0 mutes it and raising the volume does not unmute) | `osascript -e 'get volume settings'`; fix with `osascript -e 'set volume without output muted'` |
| Mac speakers seem off, helper running and log says "started" | Speaker slider very low (found at 9% on 2026-12-02, cause unknown) | `au list` volume column; raise it in Audio MIDI Setup |
| Speakers too loud / quiet against the Katana | Speaker slider in Audio MIDI Setup is the balance (§2.5) | `au list` volume column |
| Mac will not idle-sleep | Helper not stopping after silence | `pmset -g assertions` shows `EQMOutputExport` held with nothing playing |
| Pitch wrong or helper keeps restarting | Sample-rate mismatch between Export and speakers | `au list` rate column (helper sets the speakers to match) |
| All audio dies when playback starts | eqMac driver crash, issue #1004 (§4) | Console logs for `coreaudiod` / eqMac driver |

### 6.4 Device UIDs

- `EQMOutputCapture`: eqMac's virtual output (hidden while eqMac is off). Name is "<target> (eqMac)".
- `EQMOutputExport`: eqMac Export, dry input.
- `BuiltInSpeakerDevice`: MacBook Pro Speakers.
- `BuiltInHeadphoneOutputDevice`: External Headphones (the jack).

### 6.5 Measuring the delay of each path

Pause other audio first. Confidence above ~50 is a clean reading; below ~10 means the mic barely heard it.

```sh
cd tools && swiftc -O sync.swift -o sync
m(){ (afplay noise.wav &); sleep 0.6; ./sync EQMOutputExport BuiltInMicrophoneDevice 4.2; sleep 0.8; }

# Katana alone: stop the helper, measure, start it again
launchctl bootout gui/$(id -u)/local.dryspeakers; m; m; m
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.dryspeakers.plist

# Speakers: with both playing, the speakers dominate at the Mac's mic
m; m
```

- New `delayMs` = current `delayMs` + (Katana delay − speaker delay).
- Do not silence the Katana by setting eqMac's volume to 0: that mutes eqMac and it stays muted (§6.3).

## 7. History (2026-12-02)

1. **Multi-Output attempts:** both eqMac settings failed (§5). A Multi-Output of speakers + headphones behind eqMac worked but EQ'd both; removed.
2. **Export route found:** test tones showed eqMac Export is pre-EQ (§2.2). First helper built: 30 ms cushion, crude resync.
3. **Scope tightened:** helper limited to "eqMac is feeding the headphone jack", so AirPods and other targets never get a speaker copy (§2.3).
4. **Login item installed** (§3).
5. **Echo reported:** measured Katana ~65 ms vs speakers 96 ms. Helper rewritten with real drift correction, 128-frame buffers and `delayMs`; now ~64 ms on both (§2.4).
6. **Side effect fixed:** a volume-to-zero test left eqMac muted, which silenced the Katana; unmuted (§6.3).
7. **Volume keys:** helper changed to follow eqMac's volume and mute (§2.5). Speaker slider found at 9% (cause unknown), now 85% as the balance.
8. **Menu bar slider:** echo still heard, so the helper got a menu bar icon with a delay slider, − / + buttons and a live buffer reading (§2.4).
9. **Lower floor:** slider was at its 2 ms minimum and the speakers still seemed late. IO buffers cut from 128 to 32 frames and the minimum lowered to 1 ms; not re-measured. Delaying the Katana via BlackHole discussed, not built (§8).
10. **Katana delay deferred:** decided not to build it for now; design kept in §8.
11. **Pause toggle:** "Pause speakers" added to the menu, after questions about the microphone indicator (§2.3.1).

## 8. Deferred: delaying the Katana path

Decided on 2026-12-02 not to build this for now. Kept here so it can be picked up later.

### 8.1 Why it would be needed

- **Speaker floor:** the speaker delay cannot go below the 1 ms minimum (§2.4), so the speakers can never be made earlier than that.
- **"Negative delay":** the only way to put the speakers ahead is to make the Katana later.
- **Blocker today:** eqMac plays the EQ'd sound straight to the headphone jack, so nothing sits in that path to delay it.

### 8.2 Design

```
apps ──> eqMac virtual device
              ├─> eqMac app: EQ ──> BlackHole 16ch ──> helper (Katana delay) ──> External Headphones (jack → Katana)
              └─> eqMac Export (dry) ──> helper (speaker delay) ──> MacBook Pro Speakers
```

- **eqMac output:** changed from External Headphones to BlackHole 16ch (already installed).
- **Helper:** a second bridge, BlackHole → `BuiltInHeadphoneOutputDevice`, reusing the same ring buffer and drift correction.
- **Menu:** a second slider, "Katana delay", next to "Speaker delay"; either side can then be pushed later.
- **When it runs (§2.3):** the check for "eqMac is feeding the jack" would become "eqMac is feeding BlackHole and headphones are plugged in".

### 8.3 Alternatives

- **A. Katana via BlackHole (above):**
  - Pro: full control of both delays, no new software.
  - Con: every sound to the Katana gets at least ~4 ms later; BlackHole 16ch is tied up.
- **B. Leave as is:**
  - Pro: nothing to build, Katana path stays as short as eqMac allows.
  - Con: speakers cannot be moved earlier than the 1 ms floor.
- **C. Do the EQ in the helper and drop eqMac:**
  - Pro: one app owns both paths, lowest possible delay on each.
  - Con: a rewrite, and loses eqMac's EQ interface and presets.
- **Recommendation:** B for now (current decision). Move to A only if a measurement (§6.5) shows the speakers late at the 1 ms minimum.

### 8.4 Open questions before building A

- **Volume keys:** eqMac would be setting BlackHole's volume. Unknown whether that still sets the Katana level; if not, the helper applies the volume itself, as it does for the speakers (§2.5).
- **eqMac auto-switching:** unknown whether eqMac moves its output back to External Headphones when the jack is plugged in.
- **Sample rate:** BlackHole and the jack must run at the same rate; the helper would set it, as it does for the speakers.
- **BlackHole in use elsewhere:** any recording or capture setup that uses BlackHole 16ch would clash.
