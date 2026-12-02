# FAQ: EQ'd Katana + dry Mac speakers

How the setup works, what is installed and how to debug it are in [README.md](README.md). This file only covers everyday use.

## Daily use

### How do I turn it on?
- Plug the Katana into the headphone jack and switch eqMac on.
- The menu bar Sound list shows "External Headphones (eqMac)".
- The Mac speakers start playing the un-EQ'd copy by themselves.

### How do I go back to a normal Mac?
- Switch eqMac off with its power toggle.
- Sound goes plain to whatever is selected; the Mac speakers stop getting a copy.

### Is there a new output device to pick in the menu bar?
- No. The helper is invisible and follows eqMac.
- eqMac's on/off switch is the only control.

### I plugged normal headphones into the jack instead of the Katana. How do I stop the EQ?
- Switch eqMac off.
- The Mac cannot tell the Katana from other wired headphones (both are "External Headphones"), so it cannot do this for you.

### I only want the Mac speakers.
- Pick MacBook Pro Speakers in the menu bar Sound list.
- eqMac bypasses that device and the helper stays idle.

### What about AirPods or other Bluetooth headphones?
- Pick them in the Sound list as usual.
- The current AirPods Pro and WH-1000XM4 are marked bypass in eqMac, so they play normally.
- The Mac speakers never get a copy unless eqMac is feeding the headphone jack.
- A new device whose name shows "(eqMac)" is being EQ'd; mark it as bypass in eqMac's output settings if you don't want that.

### Does it cover all system audio or just one app?
- All system audio that goes through eqMac.

## Volume

### How do I change the volume?
- Use the volume keys or the menu bar slider. They change the Katana and the Mac speakers together, and mute silences both.

### How do I make only the Mac speakers louder or quieter?
- Audio MIDI Setup → MacBook Pro Speakers → Output tab → Primary slider. This is the balance against the Katana, and it sticks.

### Can the Mac speakers stay at a fixed level instead?
- Yes, see README §2.5.

## Behaviour

### Do I need to tick "Drift Correction" anywhere?
- No. There is no Multi-Output Device, so there is no checkbox.
- The helper does its own drift correction and holds a fixed delay (README §2.4).

### I hear an echo between the Katana and the Mac speakers.
- The two paths were measured and lined up to within a few ms on 2026-12-02.
- If an echo comes back, nudge the speaker delay with the slider under the DrySpeakers icon in the menu bar, or: `defaults write local.dryspeakers delayMs -float 15` (default 10; higher = speakers later). It applies within a second.
- The slider stops at 1 ms. If the speakers are still late there, the speaker side is out of room; the option left is delaying the Katana (README §4).
- Crackle on the speakers after lowering the slider: raise it a millisecond or two.
- To measure instead of guessing, see README §6.5.

### Everything went silent although eqMac is on.
- eqMac is probably muted, and the Mac speakers follow its mute. Unmute from the menu bar volume, or see README §6.3.

### Is the helper expensive to leave running?
- No. Measured at about 0.4 s of CPU per minute of playback (under 1% of one core) and 9 MB of memory, with the current low-delay version.
- It goes idle 5 s after audio stops.

### Does it start by itself?
- Yes, at login, and it restarts if it quits.
- eqMac must also be running and switched on; enable eqMac's own launch-at-login setting.

### Will it survive sleep and closing the lid?
- It is designed to, but this has not been tested yet.
- If the speakers stay silent after waking, see README §6.

### Why not just use a Multi-Output Device in Audio MIDI Setup?
- eqMac either switches itself off or creates a feedback loop (README §5).

### eqMac updated and the Mac speakers went silent or sound EQ'd.
- The setup depends on a hidden eqMac device that an update can change (README §3.4 has the check).

## Removing it

### How do I turn the helper off for good?
- Run the three commands in README §3.3.

### Why does macOS say DrySpeakers is using the microphone?
- It reads eqMac Export, a copy of your system audio. macOS treats any input device as a microphone; the real mic is never opened.
- The permission is required: without it the Mac speakers go silent.
- To stop it reading anything for a while, tick "Pause speakers" under the DrySpeakers menu bar icon (README §2.3.1).
