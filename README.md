# Sona for Mac

**12 December 2026 · 1.1.1 local preview · Grok Build.** Built from an empty directory with Swift 5 language mode, SwiftUI and AppKit. One non-activating Voice Lens sits near the pointer. The Thought Stream is the single searchable, editable history for ideas, dictations, translations, captions, proofreading and call notes. This build adds background WhatsApp call suggestions and a visible permission state to the cobalt glass redesign.

- Local build: `~/Developer/Sona/build/Sona.app` (arm64 + x86_64, macOS 12.0 minimum).
- Offline visual tour: `~/Downloads/2026-12-12-Sona/index.html`. Its images use sample content, not recordings or the owner's library.
- [Interaction and implementation plan](PLAN.md). No third-party Swift packages.

## Use your Grok Build login

Quit any older preview with ⌘Q, open the new app and choose **Settings → Voice & writing** (⌘,). Set **Speech recognition → On this Mac** and **Writing assistant → Grok Build**. On this Mac those are the first-run defaults; an existing API configuration is preserved until you change it. **Test connection** sends a fixed sample sentence, never a card or recording. If signed out, run `grok login` in Terminal and test again.

Sona detects `~/.grok/bin/grok`, `/opt/homebrew/bin/grok` or `/usr/local/bin/grok`. The [headless CLI](https://docs.grok.com/build/cli/headless-scripting) handles its own authentication and sends requested text to Grok 4.7. Sona does not read or copy login tokens. It supplies one JSON message over stdin, with tool use denied, in an empty temporary directory. Build keeps its own session history, even with cross-session memory off. Your [plan’s usage limits](https://docs.grok.com/build/agents-window/models-and-pricing) apply. Cancelling a request or deleting a card cannot recall text already sent.

**Local only** keeps writing on this Mac. **Grok Build** and **xAI API** each enable proofreading, translations, replies and structured briefs. Automatic grammar cleanup is off by default, skips search and terminal fields, and turns off if you change writing providers. When enabled, it sends dictated text and may add several seconds. Slow or unsafe edits leave the locally prepared words intact. Build failures never retry against the API.

## First minute

1. Open `build/Sona.app`. If a previous build is still running, quit Sona with ⌘Q first. Closing the window alone leaves the menu bar control running.
2. Choose **Try dictation**. On Macs with on-device Apple Speech, allow Microphone and Speech Recognition. Otherwise choose xAI streaming with your own API key, or **Skip setup** and write a card.
3. Say “Meet at four, wait, I meant at five.” Choose **Finish thought**. This creates a real, editable card.
4. Choose **Enable Control** and allow Sona in System Settings → Privacy & Security → Accessibility. Return to Sona and open the stream. No Input Monitoring request is made. If necessary, use **Check access** in Settings (⌘,).

Try the following in a disposable text document before using your normal work apps:

- **Tap Control** to start, then tap again to finish. In Sona this creates a thought. In another app it tries the original editor. If focus, selection or text changed, use **Click to insert** or **Copy**. Sona never presses Return to submit. Terminal insertion accepts only bounded, single-line text and does not read scrollback.
- **Hold Control** for at least 420 ms and release to proofread a selection or eligible short draft. Local mode fixes basic spacing and capitalization. With Grok Build or the API, the same word-preservation checks guard the model’s edit. Use ⌘Z in the editor when it supports native undo; the original is also kept on the card.
- **Double-tap Control** to show rolling captions. Mac audio is opt-in on macOS 13 or later; otherwise captions use the mic. A short hold after active system sound prevents rapid switching.
- **Tap Control + Option** together to translate. Sona prefers a selection, then the visible document or conversation pane. Optional Vision OCR reads the front window locally. Short, ambiguous, mixed-language or non-prose content may intentionally produce no result. **Reply in …** translates your speech back. Only a previously captured, unchanged empty chat composer is eligible for automatic placement.
- **Esc** discards an active interaction. Plain Escape passes through when idle. Typing, other modifiers, clicks, drags and scrolling disqualify Control gestures. The first tap primes a bounded local buffer during the 230 ms double-tap interval; no audio is sent before the intent is confirmed.

Use ⌘F to search, ⌘N to speak or the pencil to write. Expand any card and use **Make brief** or the `…` menu for a structured brief. You can edit its title, summary, decisions, next steps and questions, then copy Markdown. Editing the source clears the old brief. Teach local spelling in Settings, one term per line, e.g. `SwiftUI` or `so nah = Sona`.

## Calls, permissions and privacy

- **Recognize calls** in Settings → Control & privacy is off by default. If switched on but paused, enable the current Sona build in System Settings → Privacy & Security → Accessibility. Return to Sona and click **Check access**. Global shortcuts do not need to be on. Sona never answers calls, begins recording automatically, or creates notes just because a call rang.
- **Test WhatsApp:** Have the other person answer a call in the native Mac app. With call controls visible, wait a few seconds for Sona’s menu bar icon to become a phone. Switch apps; the suggestion should persist. Choose **Take notes in WhatsApp…** or use the Thought Stream banner. Only after everyone agrees, click **Everyone agrees · Start**. **Mic only** means no direct audio from the other participant. End the call and check for notes after the controls disappear. An unanswered call should not leave a card.
- Sona checks control labels, not messages, OCR or microphone activity. It checks supported front apps and can find native WhatsApp in the background. WhatsApp needs independent hang-up, media and in-call controls in one window. Detection requires two matching checks. A dismissed offer stays quiet. A stale offer cannot start an unscoped capture. Three consecutive misses stop a tracked capture. Hidden, localized or changed controls may prevent recognition or end capture early. For an unrecognized call, deliberately choose **Take call notes…** → **Manual call notes** and stop manually.
- **Mac audio** and **Read images with Vision** are separate switches requiring the relevant macOS screen/audio capture permission. Recognized calls scope Mac audio to the detected app; manual sessions can include other Mac audio. Use headphones to reduce echo. Apple Speech provides source labels, not personal identification. With cloud transcription, speaker labels depend on the provider returning diarization. Local call notes are extractive, with English action/decision cues. No AI summary request is made automatically.
- **Presentation mode** removes the floating panel and keeps its controls in the main window and menu bar. Use it before presenting, keep the stream off the shared display, and share a single app window where possible. macOS does not guarantee that arbitrary capture clients will omit a visible panel.
- Cards are stored as text in `~/Library/Application Support/Sona/Stream.sqlite`. This is a local database, not an encrypted vault. Preferences and the personal dictionary use the `app.sona.voice` defaults domain. Audio and OCR images are not written to the library. An interruption may save a partial transcript locally; it is not automatically inserted. Cancelling a capture discards it, but cannot retract audio already transmitted.
- On-device Apple Speech never automatically falls back to cloud speech. Build receives text, not microphone or system audio. Its documented CLI does not offer streaming STT. Optional **xAI streaming** sends 16 kHz mono PCM16 to `wss://api.x.ai/v1/stt`. Independently, **xAI API** writing sends requested text to `https://api.x.ai/v1/chat/completions` using `grok-4.20-0309-non-reasoning`. Those two API options require separate API access and can incur charges. The key is a non-syncing Keychain item (`app.sona.voice.xai`); remove it in Settings → Change.
- Dictation prefers direct Accessibility edits. When permitted, proofreading can use a single host Paste edit with a temporary, local-only clipboard item. The previous contents are restored only if Sona still owns the clipboard. If an edit cannot be validated, the result stays available for manual insertion. Third-party host behavior varies.

## Coding agents

Settings → **Copy MCP config** copies the correct executable path for the running bundle. Example for this build:

```json
{
  "mcpServers": {
    "sona": {
      "command": "~/Developer/Sona/build/Sona.app/Contents/MacOS/Sona",
      "args": ["--mcp"]
    }
  }
}
```

Your client starts a read-only JSON-RPC stdio process; no network port, UI, Keychain or capture service starts in this mode. `list_thoughts` and `read_thought` mirror `resources/list` and `resources/read`. Cards are private by default. **Share with agents** exposes the ID, current text and optional brief, not the separate original, app metadata or raw turn list. Call text itself can contain speaker labels. Edits, deletion and **Stop sharing** revoke future reads. Agents may retain or forward content they already received. Only configure clients you trust.

## Rebuild and verify

Use Xcode with a current macOS SDK and SwiftPM 5.9 or newer. The local build used Xcode 26.6. Run from this directory:

```sh
bash Scripts/build.sh
open build/Sona.app
swift test --parallel --disable-swift-testing --xunit-output .build/results.xml -q
.build/debug/Sona --review build/Review
python3 -B Scripts/review.py
```

`build.sh` compiles both release triples, generates the icon, combines the slices, signs ad hoc with hardened runtime and checks the signature and build versions. Re-signing local builds can require fresh macOS permission approval. Use the packaged app, not `swift run`, for permission tests.

`SonaCore` contains the deterministic engines and SQLite store. The app target owns the platform adapters. Debug-only `--review` renders the native views into memory using fixtures. Python 3 with Pillow/WebP is needed only for contact sheets and the offline tour. `Scripts/review.py` checks the signed app’s MCP handshake without reading the owner's cards, checks the tests, verifies paired renders and writes a self-contained HTML file in the current date’s Downloads folder.

The regular suite runs offline. The following optional checks use the signed-in Build account and send three short, synthetic examples. The first command runs the same proofreading probe as Settings without launching the UI. The second exercises translation and a structured brief through the no-key writing service.

```sh
build/Sona.app/Contents/MacOS/Sona --check-build
swift test --disable-swift-testing --scratch-path .build/live -Xswiftc -DSONA_LIVE_BUILD --filter BuildLiveTests
```

**Verified locally:** 110 offline tests, both deployment targets and signatures, a stdio MCP exchange, and 35 window states plus 27 Lens states in both appearances (124 renders). The WhatsApp checks use simulated controls and call lifecycles, not a real conversation. Earlier live Grok Build checks passed without an API key: proofreading (7.7 s), translation (6.1 s), and a brief (8.7 s). These are individual samples, not latency guarantees. Apple Speech reported on-device support for this Mac’s locale; no live microphone was used in these checks.

**Before distribution:** exercise fresh permissions and revocation, actual speech latency and cancellation, live xAI service access, shortcut conflicts, host undo and focus changes, WhatsApp/Telegram/Slack/PDF/browser AX and OCR, consented calls and speaker attribution, screen sharing and multiple displays. Run on Intel and Monterey hardware. The build has not been Developer ID signed or notarized.
