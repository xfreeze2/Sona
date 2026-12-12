# Sona · build plan

The unit of work is one thought, not an audio file. A capture keeps its original words, its editable result and, optionally, a structured brief. Moving from the cursor to the canvas should never require starting over.

## The first minute

1. Start with a microphone and a sentence. Use Apple Speech where supported. Treat speech and writing as independent choices: a signed-in Grok Build installation can provide writing without an API key. Ask only for the permissions needed by the chosen path.
2. Try a real dictation inside Sona. The first transcript becomes a card, not a disposable demo. Escape cancels the attempt.
3. Connect Accessibility for use outside the app. Show where each Control gesture leads. The canvas and manual capture remain useful without global controls.

## Interaction contract

- Clean Control release primes a short local buffer. Commit a single tap after the double-tap interval, then send the first syllable along with the rest to the chosen recognizer. Tap again to finish. A second quick tap from idle chooses live captions instead. Discard the buffer on cancellation or any other gesture; never transmit before confirmation.
- A sustained Control press commits proofreading on release, only if no other input intervened. Control + Option must also be a completed, clean chord. Other modifier combinations, keyboard, mouse and scroll activity disqualify gestures. Only an active operation owns plain Escape.
- Compare the original destination to the current focus and selection before inserting. Use an ordinary edit for host undo. Never submit a message, alter a secure field or paste into an unexpected destination. Keep a result available when automatic insertion is unsafe.
- Translation runs only on request: selected text, visible conversation/document, then local OCR of that window. Require strong language evidence. Voice reply translates back into the source language; insertion never sends.
- Captions prefer active Mac audio, then the mic with a delay to avoid chatter. Calls require deliberate consent and a visible stop control. A microphone in use is not evidence of a call. Preserve speaker turns, not recordings.

## Call recognition

- Keep suggestions opt-in and independent of Control shortcuts. If Accessibility is missing, show a paused state. Probe only supported front apps and the native WhatsApp bundle family, with a per-window time and request budget. Only inspect control metadata, never chat text, OCR or audio.
- For WhatsApp, require a hang-up control, a media control and a distinct in-call cue in one window. Veto ringing, joining and ended states. A voice-note composer is harmless only when a complete separate call toolbar is present.
- Pin the process on the first hit, offer after a second, then recheck when the user opens consent and immediately before capture. An expired offer must never become a manual recording. Stop a tracked capture after three consecutive misses. Do not re-offer a dismissed call until the controls disappear.
- Test routing, simulated accessibility trees, consent and call lifetimes offline. A live compatibility check needs the user to grant Accessibility and an answered WhatsApp call. Neither a missed call nor a synthetic toolbar proves the installed app exposes these controls.

## Visual contract

One resizable native window, a narrow time margin and a continuous writing surface. Expand the thought in place. Keep the original close to any AI changes and sharing off by default. Use the groove-based Sona mark (cobalt → iris), cool mineral surfaces, restrained ink and one signal blue. The same mark, typography and level meters carry through setup, listening, translation and captions. Glass is for the non-activating Lens; legibility and Reduce Motion/Transparency take priority.

## Build order and release checks

1. Swift 5 mode, macOS 12 deployment, no package dependencies. Isolate deterministic engines in `SonaCore`; bind platform APIs in the executable. Test event traces, text invariants, transport transcripts, language and call evidence, persistence and JSON-RPC using fixtures.
2. Complete tap → transcript → safe insertion → local card first. Then add proofreading, captions, translation/reply and call notes on the same cancellation path.
3. Add local search, editing, brief generation and explicit sharing over read-only `--mcp` stdio. No agent listener, key access or permissions in server mode. Keep audio in bounded memory; store text locally.
4. Render the actual views in both appearances with isolated sample data. Check short and long text, empty and failure states, button reachability and keyboard behavior. Inspect both Mach-O slices and deployment targets and run an end-to-end MCP exchange.
5. Separate local verification from release: test live permissions, secure inputs, shortcut collisions, paste/undo, provider credentials, actual calls, screen sharing, old macOS and Intel hardware before distribution. Sign and notarize only with a distributor's identity.

## Writing and speech

Grok Build owns its login. Invoke its documented headless mode in an empty directory with a single JSON request on stdin, tool use denied and a bounded, cancellable reply. Share response validation with the public xAI API. Disclose that Build saves sessions. Never switch to the API after a failed Build request or silently transfer permission for automatic cleanup.

Keep ordinary dictation independent of CLI startup and model latency. The CLI handles text, not live PCM. On-device speech is the no-key route. Direct xAI streaming and direct xAI writing each require an explicit selection and the owner's separate Keychain key.

## Boundaries

Accessibility does not grant microphone, Speech or screen/audio recording access. ScreenCaptureKit system audio requires macOS 13; Monterey can use the mic. Window sharing exclusions are not reliable across capture clients, so presentation mode must actually remove the panel. No promise of universal shortcut exclusivity, speaker identification or language recognition: abstain when evidence is weak.
