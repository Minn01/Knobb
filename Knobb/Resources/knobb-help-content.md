
# Knobb: Help screen content

Text for the Help screen, plus short notes for whoever builds it (Xcode's Claude Agent).
Copy is final unless marked **[verify]**, which means it depends on testing in a real call.

---

## Screen layout (matches the "Help" artboards in the design canvas)

- Back button ("Menu") top left, returns to the main menu
- Title: **What is Knobb?**
- Intro paragraph
- "How it works" label, then 3 numbered rows
- "Questions" label, then an accordion of questions (one open at a time, first one open by default)
- Footer: `Knobb v0.1` on the left, `No drivers. No installer.` on the right

Style: same dark and light palettes as the other screens, orange accent `#ff5a36` (dark) / `#ee4a22` (light) used only for the step numbers. Title in Space Grotesk bold; everything else in the system font. Content scrolls if it doesn't fit.

---

## Title

What is Knobb?

## Intro

Knobb gives every app its own volume slider. Turn the call down without turning your music down. That's all it does.

## How it works

1. Play sound in any app.
2. Open Knobb and tap App volume.
3. Drag that app's slider up or down.

---

## Questions

### Why does Knobb ask for audio access?
To change an app's volume, Knobb has to receive that app's sound, adjust it, and play it back. macOS asks you first. Knobb never records or saves audio.

### Can it change my microphone?
No. Knobb only changes the sound apps play, like the other person's voice in a call. It can't change how loud you sound to others, and it doesn't need to.

### Why does my whole browser change?
Web apps like Google Meet or Teams in a browser share one audio source with every other tab. When you move the browser's slider, everything playing in that browser moves with it. Desktop apps like Zoom get their own slider.

### An app is missing from the list
Knobb only lists apps that are making sound right now. Start playing something in the app, and it will appear.

### Why can't I change the volume on my monitor or speaker? *(optional extra)*
Some outputs, such as certain HDMI monitors and USB speakers, don't have a software volume control. "Keep system volume at 100%" won't work on those, but the app sliders still do.

### Something sounds wrong in a call **[verify]**
If the other person hears an echo, or the call sounds odd, set that app's slider back to 100%. Knobb stops touching the app when it's at 100%.

### Bluetooth headphones **[verify]**
When a call starts, Bluetooth headphones may switch to a lower-quality mode. Knobb will follow the change. If the sound cuts out for a moment, that's the headphones switching.

---

## Footer

Left: `Knobb v0.1`
Right: `No drivers. No installer.`

---

## Notes for the developer

- Static content, no network access. A `ScrollView` with simple SwiftUI views is enough: a `VStack` for the steps and `DisclosureGroup`-style rows for the questions (or a small custom accordion to match the design).
- Keep the copy in one place (for example a `HelpContent.swift` with an array of `(question, answer)` pairs) so it's easy to edit later.
- Only use the app version in the footer from `Bundle.main` (`CFBundleShortVersionString`), don't hardcode it.
- The **[verify]** items depend on real-call testing (echo cancellation and Bluetooth switching are in the README's risk list). Don't ship them until they've been checked, or remove them.
