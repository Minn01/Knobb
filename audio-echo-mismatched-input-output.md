# Echo from mismatched audio input and output (calls)

## Problem

When a call app's output is routed to one device (e.g. Mac speakers) while its microphone is another (e.g. earphone mic), the other caller hears an echo.

## Why it happens

- Knobb taps the app with `muteBehavior = .mutedWhenTapped` (`AppTap.swift`). The app's own output is silenced and Knobb replays it on the chosen device through a private aggregate device.
- The call app's echo canceller (macOS voice processing) expects what it plays to be what comes out of the speakers it chose. Knobb's detour adds latency and a different device, so the canceller can't line things up and doesn't remove the far-end voice.
- A mic on a different physical device from the speakers makes this worse. Echo cancellation works best with a matched pair (e.g. built-in mic + built-in speakers).
- The speaker sound still reaches the other mic acoustically and goes back to the other caller.

This is the likely cause, not a verified one.

## What Knobb can and can't control

- **Can:** the output side (it owns the tap), and the system default input device.
- **Can't:** set another app's microphone. macOS has no public per-app input API.
- The system default input is one global setting. Changing it moves every app that follows the default. Apps with an explicitly chosen mic stay put:
  - Zoom, Teams, Webex (own mic dropdown; "Same as System" follows the default)
  - Discord, Slack huddles (store their own device)
  - Chrome / Edge / Firefox web calls (mic stored per site)
  - FaceTime and most Apple apps mostly follow the system default

  (From general knowledge. Behavior varies by version.)
- No generic way to change those apps' mic. Scripting their settings UI via Accessibility is brittle, and a virtual driver is too large. Not doing either.
- Not an option: leaving call apps untapped. Per-app routing and volume for calls must keep working.

## Detection

Warn on actual simultaneous use, not on a list of call apps:

- The app's process has `isRunningInput && isRunningOutput` at the same time (covers calls, game voice chat, dictation, monitoring while recording; play-only or record-only apps never trigger it).
- Knobb is changing its audio (tap exists or output is routed).
- The mic and the output device aren't the same hardware. Compare related devices / transport type, not just UIDs: AirPods are one device, while built-in mic and built-in speakers are two devices that belong together and must not trigger a false warning.

**To verify first:** that `kAudioProcessPropertyDevices` on the process object reports input devices (docs describe output). If it only reports output, fall back to comparing against the system default input and soften the wording.

## Warning behavior (loose, never blocking)

- Wording says "may echo", since detection can be wrong.
- Shown in a normal, non-modal standalone window (or inline in the app row). Sheets and alerts on a menu bar popover are unreliable. It never blocks anything and closes with one click.
- Once per call/session, not repeatedly.
- No action is ever forced. Guidance is text only; the user works it out.
- "Stay like this" is remembered per app. Settings has a way to reset those choices.

## Options in the warning

1. **Switch output back to match the mic.** Routes the app to the mic's device. If that device is the current default, clear the routing. The slider level, mute and boost are not touched, and the tap carries on as before. An undo to the previous routing can be added if wanted.
2. **Stay like this.** For cases where input and output aren't truly used together. Remembered per app.
3. **Switch input to match output.** Opt-in setting.
   - Changes the system default mic, then restores the previous input when the app stops using input.
   - Setting description: "Changes your Mac's default microphone for all apps that follow it, then switches it back afterward."
   - After switching, Knobb re-reads the app's input device. If the app followed, the warning clears. If not, it shows manual guidance: "[App] uses its own mic setting. Open its audio settings and set the microphone to [device]." This works for any app with no app-specific code.
   - Optional per-app hints: Zoom: Settings → Audio; Teams: Settings → Devices; Meet: ⋮ → Settings → Audio; Discord: Voice & Video.

## Implementation order

1. Verify the process input-device property (above).
2. Detection of simultaneous use plus the matching check.
3. Standalone non-modal warning window with the three options.
4. Opt-in setting for switching the default input, with restore.
5. Persist "stay like this" per app, with a reset in Settings.

## Separate feature note

Add a **"Reset everything to default"** button in the main volume slider section. It sets every app back to 100%, clears mutes, and clears routing, so every tap is removed and Knobb leaves all apps untouched.
