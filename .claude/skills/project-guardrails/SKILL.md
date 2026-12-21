---
name: project-guardrails
description: Blurt's hard "don't do this" rules — architecture decisions that were made deliberately and reverted before. Load this before adding or changing engine/app/build/test code so you don't reintroduce something that was intentionally removed.
user-invocable: false
---

# Blurt guardrails

These are settled decisions. Don't reintroduce them; if a task seems to require
one, stop and ask the user first. This is the fast "don't" list; AGENTS.md's
"Settled decisions" list is the fuller reference and the source of truth.

Many of these are also enforced mechanically — `scripts/check-invariants.sh`
(run by `check.sh`, including `--portable`) greps for the constructs that give
each one away, so reintroducing one fails the health check rather than depending
on this list being read. Those rules also pin a verbatim slice of the bullet
they come from in this file, so rewording or deleting one fails the gate until
someone decides whether the rule survives the edit — edit these entries
knowing that, and fix the anchor in the same change. Treat that as a backstop, not the boundary: the rules
it can't express are still here, still binding, and the reasons in this file are
what let you tell an intended exception from a mistake. Never silence a finding
with `// invariant-ok:` to get a build green — that marker is for a line that is
genuinely correct, and reaching for it means it's time to stop and ask.

## Audio

- **No `AVAudioEngine` / `installTap` capture path.** `MicCapture` builds a
  **fresh `AVCaptureSession` recorder per capture** (`CaptureSessionRecorder`;
  owner-directed move from `AVAudioRecorder`, 2026-08-25) — a long-lived engine
  bound its input graph to one device and went stale on a mic↔built-in switch
  (`-10868`, all-zero buffers), so no recorder survives across a device change.
  Keep the data output converting to 16 kHz mono 16-bit S16LE (the Sync API's
  geometry), published straight onto the feed `start()` returns with no resample
  pass. **`stop()` answers a byte count, not the audio** (owner-directed,
  2026-09-08): the recording is uploaded in chunks as it is captured, and
  accumulating the blob as well copied every byte a second time inside the
  capture lock and held a duplicate of the whole utterance until release.
- **One copy of the recording exists, for one reason.** The transcriber keeps it
  (`relay`, the SDK's `DictationClient+LiveCapFallback.swift`), on the upload's task
  and never in `MicCapture`'s capture lock, solely to back the documented
  `/v1/transcribe` fallback when `/v1/transcribe/live` refuses a recording past
  its 120 s cap (`413` with `error_code: "audio_too_large"`). That narrowed the
  2026-09-08 "no retry-from-buffer path" rule on 2026-10-29; it did not open a
  general one. Don't read the copy back for a retry, a replay, a cache or any
  other second request, don't trigger the fallback on any other error, and don't
  move the copy into `MicCapture`. `check-invariants.sh` keeps the buffered
  route's path in that one file.
- **(macOS shell) Don't pre-open the mic to make presses feel faster.** `MicCapture.warmUp()`
  is stateless on purpose — build a session, drop it — and there is no warm or
  prepared recorder to reuse. Measured on hardware: building a session (or the
  retired `prepareToRecord()`) leaves the device closed and costs ~15 ms, while
  `record()`'s `startRunning()` opens it and costs 180–600 ms, so nothing can
  pre-pay the bring-up. A warm-recorder lifecycle was tried, and its
  device-identity check, pin check, 60 s expiry and bring-up flag all existed to
  protect ~15 ms. If you want the press to feel faster, the liveness gate's
  polling is where the remaining latency actually is.

## Transcription pipeline

- **No streaming STT.** The AssemblyAI Sync API returns the full transcript in
  one response. Overlay goes "Transcribing…" → full text. The route is named
  `/v1/transcribe/live` and the `config` part must precede the `audio` part, but
  that is about the **upload**: the service starts inferring as the audio
  arrives, and still answers with one final transcript. No deltas, no partial
  results, no WebSocket — don't read the route name as permission to add them.
  The one socket in the tree is the main window's Record button
  (`AssemblyAI/Realtime/RealtimeTranscriber.swift`, the only file the gate
  exempts): a meeting or call transcribed live, partials and all. It never
  carries a dictation, so it is not a door back to streaming dictation.
  Read-aloud's TTS client (the SDK's `Speech/SpeechClient.swift`) is a
  streaming HTTP response, and it speaks text, never transcribes.
- **No separate LLM cleanup pass.** Cleanup rides in the same dictation request,
  as `config.llm_instruction` (`CleanupInstruction`). No LLM Gateway
  client for dictation, no `StylerProtocol`, no post-transcription styling
  stage. The first gateway client in the tree is the read-aloud
  feature's (`TTS/ReadAloudLLM.swift`; like every client below it sends through
  the engine's provider-neutral `GatewayConnection`, and the gateway URL lives
  only in the SDK's `Gateway/GatewayChatClient.swift`, the one file
  `check-invariants.sh` exempts from this rule): the skip-jargon listening rewrite of a selection, and
  the spoken answer to a request about one. It never cleans up a dictation, so
  it is not a door back to a cleanup pass. The second is file transcription's
  (`STT/TranscriptTransform.swift`, through the same connection): summary, key points and the
  other stock transforms over a saved transcript. It is never in the
  dictation path and nothing it writes is pasted: it runs only on a history
  entry the user opens and asks for a task, past dictations included. The
  third is the Rewrite Selection key's (`Rewrite/SelectionRewriter.swift`,
  through `GatewayConnection.send`): highlighted text rewritten as a spoken
  instruction asks, and pasted over the selection — owner-directed
  (2026-11-03). It never touches a dictation's words; the instruction it is
  given is a hand-back press's, never pasted. Its sibling, the Compose From
  Instructions key's (`Rewrite/MessageComposer.swift`, also through
  `GatewayConnection.send`), writes the text a hand-back press's spoken
  instructions describe ("a Slack reply to Dan saying…") for the app in front,
  pasted at the cursor — owner-directed (2026-11-06). Those two are the only
  gateway outputs that are pasted. Neither is a door back to a cleanup pass:
  the words they are given are instructions to work _from_, never the text
  pasted tidied up.
  The fourth is the Control Your Mac key's (`Command/VoiceCommandPlanner.swift`,
  through `GatewayConnection.send`): a spoken command turned into steps from a
  closed list (`VoiceCommandStep`) that Blurt carries out itself — the one
  gateway output acted on, owner-directed (2026-11-03). Keep it data, never
  script: no AppleScript, shell or arbitrary URL schemes, and a typed step
  still pastes through the injector. Its steps target elements on screen —
  a listed element, a named button, a menu path — never a coordinate the model
  chose; a click at an element's centre is only the fallback for one that
  refuses `AXPress`, and the destructive-action ban stays in code
  (`DestructiveGuard`, checked on every action and click), not only the
  prompt. It sees the screen through the Accessibility tree (`ScreenContext`:
  labels of actionable elements), owner-directed: no screenshots, so no Screen
  Recording permission, and never a field's contents or a password field. It
  never sees a dictation's words.
- **No local models / model downloads.** Transcription is a remote AssemblyAI
  call. No on-device ASR/LLM, no model cache, no download UI. Core ML itself is
  not banned (owner-directed, 2026-12-21): the iPhone keyboard's bundled
  next-word model runs through it (`NextWordCPU.swift`). That is the one local
  model; it ships in the bundle, is never downloaded, and never transcribes or
  rewrites.
- **There is no `config.conversation_context`.** `config.stt_prompt`
  (`STTPrompt.text`) replaced it — one string, not an array of turns. Don't add
  the turn list back alongside: both fields work and ride the same request, so
  doing so puts the same prior text on the wire twice rather than failing. And
  never send `prompt`: it is `stt_prompt`'s other name, and a request carrying
  both is a 400 (`provide only one of stt_prompt or prompt; they are the same
field`).
- **The contextual prompt carries the recent dictations + the prior chunk, and
  nothing else.** `STTPrompt.text` reads exactly two fields of
  `TranscriptionContext` (`recentTranscripts`, then `priorText` last). The app
  name, window title, field label and selected text are captured for the paste
  path and the developer-mode log and stay on the machine; the hints that used to
  carry them were deleted, not gated. Don't widen the context back out, and don't
  route that context onto the request by another path.
- **Never send `config.prompt`.** It is `config.stt_prompt` under its legacy
  name — the docs list `stt_prompt` as the field and `prompt` as also accepted —
  and the two are mutually exclusive: a request carrying both earns `400 provide
only one of stt_prompt or prompt; they are the same field`, before the audio is
  read. Adding it alongside is not a compatibility shim, it is every dictation
  failing.
- **Key terms are keyterms prompting, not context text.** They ride
  `config.keyterms_prompt` as a flat array of strings (`KeyTerms`), fitted to
  that field's own 8000-character cap _and_ its 100-term `maxItems` — two caps on
  one field, and the count is reachable under the byte budget. Don't fold them back into the context as a
  `Keywords: a, b, c.` clause, and don't also send `keyterms` or `word_boost` —
  the three names are the same feature and mutually exclusive (400 before the
  audio is read), and `keyterms_prompt` is the canonical one. Sending `word_boost`
  instead was the shape until 2026-09-10; adding a second name is never a
  compatible change.
- **The dictation API's docs are the source of truth; call it only the way they
  describe.** Every path, header, multipart part, `config` key, response key and
  error key Blurt sends or reads is one the reference documents. This route has
  been renamed a lot, and it still answers to names the docs have dropped —
  `prompt`, `keyterms`, `word_boost`, `language_code`, and `llm: null` — so **a
  200 is not evidence a field is supported, only that it has not been removed
  yet.** Treat any name absent from the docs as deprecated and don't send it,
  however well it works today: it carries no compatibility promise, so a feature
  resting on it can stop working silently. Removed under this rule on 2026-09-11:
  `llm: null` (the only rewrite off switch — hence the response-side switch
  below), the `message` error field, and `warmUp()`'s GET at the bare host root
  (→ the documented `GET /warm`). Running _tighter_ than the docs is fine, and
  `DictationPrompt.characterCap` deliberately does. Measuring is still how a claim gets
  settled — the docs have been wrong twice — but a measurement licenses
  distrusting a documented field, never sending an undocumented one.
- **Don't put the enhanced-transcripts switch back on the request.** Every
  dictation asks for the rewrite (`llm_instruction` always rides the config) and
  the switch picks between `llm_response` and `text` on the _response_
  (`AssemblyAITranscriber.transcript(from:)`). The route documents no way to
  decline: omitting `llm_instruction` only selects the service's own wording, and
  the one off switch that works — an explicit `"llm": null` — is undocumented.
  Blurt sent it until 2026-09-11. Adding an `llm` key back makes the response's
  choice unreachable.
- Don't reintroduce a "remove filler words (um, uh, like)" directive —
  `universal-3-5-pro` ignores it; it was deliberately dropped, and there is no
  prompt field to put it in now.
- **Don't set a language — not a directive, and not `config.language_codes`.**
  Pinning transcription to English hurt non-English speech. Detection was
  measured to work with no language field and no prompt (Spanish, French, German
  and Japanese clips each came back in their own language), and re-measured
  2026-09-11: a Spanish clip came back as Spanish with no field, with
  `language_codes: ["es"]`, **and** with `language_codes: ["en"]` — the field
  does not appear to constrain output on this route, so the reference's `["en"]`
  default does not describe the behaviour. Note the plural is the documented
  spelling, but the singular `language_code` is accepted too (a 200, not an
  unknown-key 400), so both are live and `KeytermsWireTests` pins both absent.
- **(macOS shell) Injection is always a clipboard paste** (save → write → ⌘V → settle →
  restore), degrading to "left it on the clipboard" when the target is lost. No
  keystroke-by-keystroke typing path, no length threshold.

## App shape

- **Dock app first — no `LSUIElement`, no menu-bar-_only_ mode.** Blurt has a
  `MenuBarExtra` status item (dictation indicator + hotkey discoverability menu,
  in `MenuBar/`) layered on the Dock icon. Keep the Dock icon
  as the guaranteed entry point: the notch can hide a status item on a crowded
  menu bar, so nothing may depend on it being visible. A menu-bar-_only_ variant
  (no Dock icon) was tried and reverted twice for that reason — don't drop the
  Dock icon or add `LSUIElement`.
- The dictation trigger is a **single lone modifier** (right ⌘ default), home-
  grown via `CGEventTap` + `DictationKeyGate`. No `KeyboardShortcuts` package, no
  key+modifier chord.
- **Pasting an API key stays beside Sign in with AssemblyAI.** Don't hide it
  from new installs or remove it: teams share one key rather than adding every
  member to their AssemblyAI account. `CredentialRows.resolve` offers it
  whenever the user isn't signed in — "Use API Key…" in the `.choice` row, or
  the key row once one is stored.
- **Updates go through Sparkle** (`UpdaterModel`, app-side only) — an
  EdDSA-signed `appcast.xml` published with each release, Sparkle's own UI,
  daily checks. Don't hand-roll a second updater or a GitHub-API checker beside
  it, don't put update code back in the engine, and don't start the updater in
  anything but the shipping bundle id (a dev build must never replace itself
  with the release). Silent install stays opt-in.

## Build / tests

- **Don't commit a generated Xcode project, `Info.plist` or `.entitlements`**
  (either app) — each is generated from its `project.yml` by every script that
  builds, and `.gitignore` covers them. Edit the yml; a committed copy brings
  back the drift check that failed unrelated PRs (#392, #415).
- The engine has **no external SPM dependencies** (Foundation/Security/
  AVFoundation/CoreAudio only). Don't add one to `Sources/BlurtEngine/`. Each
  app carries only the remote packages check.sh allowlists for it, pinned with
  `exactVersion:` on the line after the url — Sparkle (Mac), KeyboardKit
  (iPhone; free core, closed-source binary) and LicenseKit, its own dependency
  pinned beside it — and check.sh rejects any other
  URL, a `github:` shorthand, or any floating version key. Each version is
  locked to a commit in `tools/swift-pins/Package.resolved`; bump `project.yml`
  and that directory together, and never re-resolve it just because a tag moved
  upstream. A new package is an
  allowlist entry reviewed on its own, not a line in project.yml.
- Unit tests use **Swift Testing**, not XCTest (the `BlurtUITests` XCUITest
  bundle is the one exception — XCUIAutomation requires XCTest). **Never touch
  the real Keychain in tests** — `APIKeyStore` is the production item; use an
  isolated service like `KeychainStoreTests` does (or `InMemoryAPIKeyStore`), or
  you'll trigger Keychain password prompts and corrupt the real item's ACL.
- **No fallbacks in tests.** No `retryOnFailure` or re-run-until-green, and no
  audit finding excused by an element's label (mechanized): fix the flake or
  the element. Audits may excuse only system UI, by element type (#445, #465).
- UI-test-facing strings (identifiers, window titles, launch arguments, sentinel
  keys) live once in `App/Blurt/Shared/UITestIdentifiers.swift`, compiled into
  both the app and the test bundle. Don't re-add mirrored copies in
  `BlurtUITests/`.
- Don't redirect the post-build install away from `/Applications` — TCC won't
  register apps in DerivedData/`/tmp`, so permission toggles never appear.
- Don't add backwards-compat shims for removed types.

## Notarization

- Every nested mach-o **and embedded framework** must be signed with the
  hardened runtime and a **secure timestamp** (`--options runtime --timestamp`),
  or notarization rejects the build. `release-build.sh` re-signs frameworks for
  this — don't remove it.

## iPhone (App/BlurtiOS)

- **No native microphone capture in the keyboard.** The app owns native capture. For
  standalone dictation use only the bundled WebKit page after a user press with Full Access,
  microphone permission and AI consent. Keep native capture imports out of the keyboard,
  `BlurtDesign` and `BlurtiOSCore` (mechanized).
- **KeyboardKit is linked by the app only** (`App/BlurtiOS/project.yml`): the keyboard imports it
  with `link: false` and loads the app's copy through `@executable_path/../../Frameworks`; a second
  copy in the .appex is a crash or an ITMS-90206 rejection. Free core only — no licence key, no Pro
  feature, no plugin product, nothing of KeyboardKit's checked in (closed source, its own licence;
  SPM fetches the binary). On a bump, `otool -L` / `nm -u` the binary for capture or speech frameworks.
- The app's microphone is a _listening window_, opened once while the app is in front and
  kept open, not a per-press capture — the two rows marked "(macOS shell)" above do not apply.
- Insertion is the keyboard's `textDocumentProxy`; the clipboard is only the fallback when no
  keyboard is there to take the words, and the phase then says "Copied", never "Pasted".
- **Logic lives in `BlurtiOSCore`, UI in the targets** — the Mac's engine/shell split. The
  core has no SwiftUI, no views and no audio; its API is `package`, not `public` (periphery
  still sees dead code); it is static, linked by both targets. It alone is coverage-gated at
  88%. A UI hook the model needs is a shell-side extension, never SwiftUI in the core.
- **The keyboard never cancels words behind the user's back.** A cancel over a recording or a
  transcription comes only from the × key or the term field opened over a highlighted word —
  not from leaving the screen, a swipe off the mic key, or the plain +. The fuzz test enforces it.
- **No private Settings URLs** (`App-Prefs:`): `openSettingsURLString` only, and the copy names
  the whole path (Apps › Blurt › Keyboards).
- **No bundled brand fonts** — removed over their licence; `BlurtType`'s roles use system faces.
- **`SharedStore` is injected, never a global.** A value handed through initializers: `.live` only
  at the composition roots (`BlurtiOSApp`, `KeyboardViewController`), `SharedStore.scratch()` in
  every test (its own suite, its own Darwin signal names). That is what lets `BlurtiOSTests` run in
  parallel. No `static var override` to swap, no `nonisolated(unsafe) static var` in the iPhone
  code (mechanized), and no going back to serial: a test that shares other state injects it. The
  suites driving the real window, coordinator or keyboard model keep `.serialized` (their own tests
  only): the bundle is main-actor by default, and their polled waits starve each other at once.
- The full list, with every number, is `App/BlurtiOS/DESIGN.md`.
