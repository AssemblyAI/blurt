# Blurt for iPhone and iPad

The iOS app and its keyboard share the Mac app’s engine (`Sources/BlurtEngine`).

- **Library saves text on this device.** The app uses the engine’s `TranscriptStore` for
  completed dictations, with up to five on Dictation. Search or delete them in Library.
  Search treats straight and curly apostrophes alike, so typing `can't` also finds `can’t`.
  Choose New Voice Note in Library to type or dictate several passages, edit them and save
  one entry. Discarding a draft leaves no individual takes in the Library.
  The saved archive is separate from the in-memory request context. Password fields are excluded.
- **With the app closed**, tap the green mic to record directly in the keyboard. After the first
  launch with microphone permission and AI consent, the app shares the dictation key in
  the device-only App Group Keychain. Full Access is required. A bundled WebKit page
  captures 16 kHz mono PCM on demand. It has no network access or access to the credential.
  Native code streams the frames through `AssemblyAITranscriber`. Tapping again stops recording,
  Cancel drops the request, and leaving the keyboard stops capture. If the microphone
  fails to start, retry in place. Completed text waits in protected files until the
  app saves it in Library. If the save fails, the next successful save counts each new
  dictation once and clears its waiting file. Audio is never saved.
- **Optional sessions** let the app hold the microphone open between dictations.
  Enabling keyboard dictation alone leaves the mic off. Starting a session in the
  foreground opens a _listening window_ (`ListeningWindow`,
  for five idle minutes by default, with options for 15 minutes, 1 hour or until stopped). The app runs the engine's
  `DictationSession` over that always-on capture (`WindowedAudioSource`, which
  converts the phone's native audio to the 16 kHz mono PCM the dictation API wants).
- **During that window, the keyboard is a remote control.** It sends press / release / cancel with the
  text around the cursor (the same context the Mac reads through Accessibility),
  shows the phase the app publishes, inserts the words that come back through
  `textDocumentProxy`, and reads the phone's word list (`UILexicon`: contact names
  and text replacements) so names come back spelled right with no setup.
- **They talk through an App Group** (`BlurtiOSCore/BlurtShared.swift`): payloads in the
  shared defaults, Darwin notifications to wake each other. Full Access is what
  lets the keyboard reach the group — without it the keyboard still types, and says
  what it needs.
- **The keyboard** uses measured key sizes and spacing on iPhone and KeyboardKit’s
  full and floating layouts on iPad. The green mic sits above the keys on both devices.
  Ordinary fields open on letters, with numbers under 123.
  Email, URL, social and search fields get their own bottom rows. Number fields
  open on punctuation or a dedicated pad, including the regional decimal separator
  when requested. Switching fields refreshes the layout and Return key.
  While typing, the three slots beside the mic show
  the word as typed and up to two English suggestions from the first letter.
  After Space, the keyboard predicts up to three next words from the last 12 words on device.
  Next-word suggestions follow the field’s capitalization and switch to uppercase with Caps Lock.
  With Full Access, matching names and text replacement shortcuts can appear too.
  Tap the smiley beside 123 for emoji, then ABC to return to the keys.
  After you tap a suggestion, punctuation replaces the space Blurt added.
  Space accepts the highlighted correction or completion. Tap the quoted word to keep
  what you typed. Backspace removes the space and keeps the correction. Tap the
  original spelling beside the undo arrow to restore it. Hold Backspace to erase
  letters, then pairs of words.
  Debug simulator builds also evaluate [corrections that can include the preceding word](../../evals/keyboard-usage/README.md#multiword-autocorrection).
  The menu links to Words and Settings in Blurt. Manage key terms in Words.
  Close restores the same keyboard page. Tap the green mic to start recording.
  Tap the checkmark in its place to finish or × on the left to cancel.
  After dictating, tap Undo beside the menu to remove the last insertion
  and restore any text it replaced. Undo leaves saved
  dictations in the Library. Settings → Dictation Sound previews the
  Mac cue pairs and includes None. See [the design guide](DESIGN.md).

## English prediction and autocorrection

The keyboard extension bundles a four-layer English Transformer in
[NextWord](BlurtKeyboard/NextWord/). It runs locally on the CPU through Core ML and works without Full Access.
The model, its word pieces and the list of real words use 4.6 MB.
The keyboard reads at most 192 nearby characters from eligible fields. The model keeps no typing history.
The model reads the words before the cursor and the letters typed so far, and spells out
whole words a piece at a time. The same scores complete a word, predict the next one and
decide whether Space corrects what was typed.
A suggestion can require a tap even when it appears in the middle slot.
Only the highlighted correction is accepted with Space. The row stays empty while the model loads.
Dictation continues to use AssemblyAI.

Keep `nextpiece.mlmodelc`, `tokenizer.json`, `lexicon.txt` and `words.txt` together. Updating the
model also requires checking the input and output shapes in `NextPiece` and the expected
suggestions in `NextPieceTests`. The [model's README](BlurtKeyboard/NextWord/README.md) gives its design and evaluation results, and the
[source notes](BlurtKeyboard/NextWord/NOTICE.md) describe the training data. The [training scripts](../../evals/keyboard-usage/training/README.md) cover
training, export and the Python copy of the correction rule, which must stay in step with
`KeyboardSuggestions`.

## Build

For TestFlight, [request a build bump in GitHub Actions](../../RELEASE.md#ios-testflight).

```bash
cd App/BlurtiOS && xcodegen generate     # the project is generated, not committed
open BlurtiOS.xcodeproj                  # scheme BlurtiOS builds and embeds the keyboard
```

CI builds it for the simulator on every PR (`check.yml`'s `ios-build` job). On a
Mac with only the Command Line Tools — no iOS SDK — `scripts/ios-typecheck.sh`
typechecks `BlurtiOSCore` and `BlurtDesign`, and either UI module that does not
import KeyboardKit, against the Mac Catalyst frameworks with the same flags,
which catches the Swift 6 isolation errors before CI does. Running
on a phone needs Xcode with a team that can provision the App Group. The ids in
`project.yml` (`com.assemblyai.blurt.iphone`, `com.assemblyai.blurt.iphone.keyboard`,
`group.com.assemblyai.blurt.iphone`) are AssemblyAI's, so they register under the AssemblyAI team;
anyone building under another team changes them locally (see Testing on a phone).

## Dependencies

Two packages, both in `project.yml`: the local `BlurtEngine` (the pipeline the Mac app runs) and
[KeyboardKit](https://github.com/KeyboardKit/KeyboardKit) 11 — the free core and its static `KeyboardKitHostPlugin` for resolving the
return app (no licence key or Pro features), pinned with `exactVersion`, the one remote package
this app depends on. It is a closed-source binary under its own licence: nothing of it is checked in;
SPM downloads `KeyboardKit.zip` and its dependency LicenseKit's from GitHub releases at build time,
verified against the checksums their manifests pin. KeyboardKit's manifest asks for LicenseKit
`upToNextMajor(from: "2.4.1")`, so `project.yml` pins LicenseKit too (`exactVersion`, at the URL
that manifest names; 2.4.2 crashed the test host at launch). The generated project, where Xcode
writes its `Package.resolved`, is not committed, so `tools/swift-pins/Package.resolved` is the
lockfile: the commit each pinned tag names, which fixes the checksums too.
The app target links and embeds it; the keyboard imports it without linking (`link: false`) and
loads the app's copy through `@executable_path/../../Frameworks` — a second copy in the .appex is
what KeyboardKit warns crashes at runtime and what App Store validation rejects (ITMS-90206).
`check.sh`'s dependency guard allows exactly these two URLs in this file; a bump is a reviewed diff to
`project.yml` and `tools/swift-pins` together. The first resolve clones KeyboardKit's full history
(about three minutes); the scripts retry it (`ios_resolve_packages` in `scripts/ios-lib.sh`) and
fail when a package resolved to a commit other than the lockfile's (`scripts/check-package-pins.sh`).

## Design

`DESIGN.md` — the app's screens and their tokens, traced to the brand system and the Mac
app's sources; the keyboard as KeyboardKit draws it, the mic key and the bar; Apple's geometry
as the probe measured it and the parity run that checks the keyboard against it; and the
launch flags that reach the app's screens for a screenshot.

## Getting Xcode

Xcode 26.6 still works for local development. TestFlight builds, the `ios-build` CI job
and testing on an iOS 27 device use Xcode 27, which requires macOS 26.6 or later.
The Mac App Store is one way. The other is Apple's developer site through
[`xcodes`](https://github.com/XcodesOrg/xcodes): Homebrew cannot build it without Xcode
already present (chicken and egg), so take the prebuilt binary —
`gh release download --repo XcodesOrg/xcodes --pattern xcodes.zip`, unzip, put `xcodes` on
`PATH` — then `xcodes install 27.0 --select`. It signs in with an Apple ID that has accepted
the Apple Developer Agreement at developer.apple.com/account; a company-managed Apple ID
(Apple Business Manager) cannot accept it and gets a 403, so use a personal one for the
download. The archive lands in `~/Library/Application Support/com.robotsandpencils.xcodes/`;
an 83 KB "xip" there is a saved error page, delete it and retry.

## Logic and UI

The iPhone code splits the way the Mac's does. **`BlurtiOSCore/`** is the logic — the App Group
contract, the keyboard's model and rules, the voice state, term packs, the relay injector — and
plays the part `BlurtEngine` plays for the Mac shell: no SwiftUI, views or native capture APIs. The
app (`BlurtiOS/Sources`) and the keyboard (`BlurtKeyboard/Sources`) are the UI on top of it, drawn
with standard SwiftUI controls. **`BlurtDesign/`** provides the generated tokens, shared palette,
wordmark and the label layout for long accessibility text.

Within the core, `KeyboardModel` applies the visible phase and local errors through
`showSnapshot` and `setLocalError`. Each controller has its own `KeyboardMailbox` for
sending commands and taking addressed results once, and `KeyboardTimers` for the heartbeat,
stop grace period, retry deadlines and notices. `KeyboardLexicon` handles the word list
independently of the controller lifetime.

It is a static framework, so the app and the keyboard each link their own copy beside the
engine's, and its API is `package` (one `SWIFT_PACKAGE_NAME` across the project), not `public`:
nothing outside this project can see it, and periphery still reports what nothing uses. The
keyboard's keys and bar take KeyboardKit's own colours; the two brand tints it keeps are
`BlurtTint`'s (`BlurtKeyboard/Sources`).

## Unit tests

`scripts/ios-test.sh` runs `BlurtiOSTests` on a simulator (CI's `ios-build` job runs it after
the build): the core's logic — the App Group contract (key terms, stale snapshots), the
keyboard's spelling suggestions and dictation insertion against a
fake text field, the handshake against the app's phases, the Darwin signals, term packs — and what
the UI builds on it (the voice state, the layout with the mic against KeyboardKit's own, the
tokens). The engine's
own tests stay `swift test`. Anything with a rule in `DESIGN.md` should have a test here; every
number in `DESIGN.md` › The two processes has one in `SessionContractNumbersTests`, which reads
it off its named constant and greps the table for the constant's name beside the value the code
holds, so the table and the code cannot drift apart silently.

The tests run in parallel. Nothing reaches the App Group through a global: `SharedStore` is handed
to every type that reads it (`.live` only in `BlurtiOSApp` and the keyboard's
`KeyboardViewController`), and each test builds its own with `SharedStore.scratch()` — a suite of
its own, its Darwin signals under its own prefix — so no test sees another's records or hears its
signals. A test that would share anything else (the coordinator's process defaults, the relay's
pasteboard) injects that too.

The suite holds the same gates as the engine's: warnings are errors, a plain run fails when
`BlurtiOSCore` drops below the engine's own line-coverage floor (`MIN_IOS_COVERAGE`, 88%, in the
script — raise it as coverage grows, never lower it to land a change), and CI's `ios-sanitizers`
job runs it again under ThreadSanitizer and AddressSanitizer (`BLURT_IOS_SANITIZER=thread` or
`address` locally). `scripts/ios-check.sh` runs the whole iPhone bar in one go — the tests and
the coverage gate, then `swiftlint analyze` and periphery over this project — and is what a local
`scripts/check.sh` runs; CI runs its steps in two parallel jobs (`ios-build` and `ios-static`). The
views are not in the coverage figure, as the Mac shell's aren't in the engine's:
the keyboard is measured against Apple's by the parity probe (`scripts/keyboard-parity.sh`) and
checked on sight through the probe's screenshots and flows (`scripts/ios-keyboard-shot.sh`,
`scripts/ios-keyboard-flows.sh`).

## Testing in the simulator

Signing and the team don't matter here, and the App Group works, so the whole
loop runs (`scripts/ios-lib.sh` holds the one signing recipe and the simulator pick). `AVCaptureSession` carries no audio in the simulator, so the app uses
`SimulatorAudioSource` (an Audio Queue on the Mac's microphone) there and
`WindowedAudioSource` on a phone.

```bash
scripts/ios-sim.sh                          # generate, build, boot, install, grant mic, launch
scripts/ios-sim.sh --screenshot shot.png    # …and capture the screen
BLURT_SIM_DEVICE="iPad Pro 13-inch (M5)" scripts/ios-sim.sh
```

Xcode 27 replaced Simulator.app with Device Hub (`Xcode.app/Contents/Applications/DeviceHub.app`),
which the script opens; turn off its **Always simulate hardware keyboard** setting (Device Hub →
Settings…) or no on-screen keyboard ever appears. In **Settings › General › Keyboard › Keyboards**,
tap **Add New Keyboard** and choose **Blurt**. Then go to **Settings › Apps › Blurt › Keyboards**
and turn on **Allow Full Access**. Turn the session on in Blurt. In Notes, hold the globe key,
pick Blurt and tap the mic. The keyboard's crash logs, if any, land in `~/Library/Logs/DiagnosticReports/BlurtKeyboard-*`,
and `xcrun simctl spawn booted log show --last 5m --predicate 'process == "BlurtKeyboard"'`
shows its console.

The listening window is one state machine (`BlurtiOSCore/ListeningWindowMachine.swift`) read by one
interpreter (`BlurtiOS/Sources/ListeningWindow.swift`): what the app publishes for the keyboard is the
`listeningState` record (DESIGN.md › The two processes, and every number — the readiness record, its
15 s lease, the lifetime from the last word, the interruption rules), and every transition is one log
line, `window <from> → <to> on <event> gen=<n> launch=<uuid>`, under the `ListeningWindow` category.
The switch shows “Starting the session…” immediately. The keyboard waits for an open window
with a live microphone. Stop cancels startup, and a start that takes longer than five seconds
returns the switch to off with a retry message. A system call already in progress may still
need to return. Blurt closes that source before starting another attempt.

Two debug launch arguments shape it: `-BlurtIdleMode held|pip` picks what the mic does between
dictations (held open by default, or parked under an experimental Picture in Picture keeper
in Debug builds only), and
`-BlurtDeviceTrace YES` writes one JSON line per transition, command, ack, watchdog release, result
and hop to `Library/Logs/Blurt/trace.jsonl` — ids, states, reasons and times, never the dictated text.
The console for both processes is one predicate:

```bash
xcrun simctl spawn booted log show --last 5m \
  --predicate 'subsystem == "com.assemblyai.blurt.iphone" AND category IN {"ListeningWindow", "Capture", "Commands", "Relay", "Keyboard"}'
```

Two environment variables shape the simulator's microphone in a debug build. They reach the
app through `simctl launch`, which forwards every `SIMCTL_CHILD_*` variable it finds, so
`SIMCTL_CHILD_BLURT_SIM_FAULT=refuseStart scripts/ios-sim.sh` sets one for the launch.
`BLURT_SIM_AUDIO_FILE=<path>` plays a 16 kHz mono 16-bit WAV into every utterance in place of
the Mac's microphone, so a probe dictates real speech with nobody speaking. `BLURT_SIM_FAULT`
makes the source fail the way a phone's microphone does (`SimulatorAudioSource+Fault.swift`),
with the same typed failures (`ListeningSourceFailure`) and events (`SourceEvent`), so the app's
and the keyboard's answers to each can be seen without a phone call. The timed ones count from
the moment the session turns on; the app's log lines for them say `(simulated)`.

| `BLURT_SIM_FAULT`       | What the microphone does                                                                                                                                                          |
| ----------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `refuseStart`           | every start — turning the session on, a hold, a parked press — throws `configureFailed(-12782)`, the simulator's own capture error                                                |
| `refuseBackgroundStart` | the session turns on and holds; a parked press's start throws `backgroundStartRefused(561015905)`, iOS's `!rec`                                                                   |
| `silentFrames`          | 100 ms chunks of zeros without using the Mac’s microphone. An utterance trips `silent` after the 3 s startup grace (1 s after sound)                                              |
| `interruptAfter:<s>`    | after `<s>` seconds the microphone is taken (`interrupted(audioDeviceInUseByAnotherClient)`: no frames, presses refused) and given back `<s>` seconds later (`interruptionEnded`) |
| `runtimeErrorAfter:<s>` | after `<s>` seconds the session dies (`runtimeError(-12782)`) and stays dead until the session is turned off                                                                      |
| `routeChangeAfter:<s>`  | after `<s>` seconds the route changes (`routeChanged(newDeviceAvailable, BluetoothHFP)`); nothing else changes                                                                    |

## Testing on a phone

`scripts/ios-device.sh` is the whole loop on a real iPhone, with Xcode's command-line tools
only — no Xcode window, no debugger — and the device gate a capture change runs before it
lands: `preflight → install → launch → dictate → pull → syslog --negative`.

Once: Xcode 26.6 or newer (a phone on iOS 27 needs Xcode 27, which needs macOS 26.6; see
Getting Xcode), then `sudo xcode-select -s /Applications/Xcode.app`,
`sudo xcodebuild -license accept`, `sudo xcodebuild -runFirstLaunch` (a phone needs no
`-downloadPlatform`), and `scripts/bootstrap.sh` for xcodegen. Sign in to Xcode with an Apple ID on
the org's team (Settings → Accounts): the App Group needs a paid team, a free Personal Team cannot
register one. The build signs on AssemblyAI's (`BLURT_TEAM`, default `B2VQF7Q2QY`); automatic
signing registers `com.assemblyai.blurt.iphone`, `com.assemblyai.blurt.iphone.keyboard` and
`group.com.assemblyai.blurt.iphone` under it on the first build, and fails if another team already
owns them. The phone: plugged in, unlocked, "Trust This Computer" accepted, Developer Mode on
(Settings › Privacy & Security). `BLURT_DEVICE` names it by UDID or name; the default is Neil's
iPhone 13.

1. `scripts/ios-device.sh preflight` — the phone is `available` or `connected` in `xcrun devicectl list devices`,
   Developer Mode is on, it has been unlocked since it booted, whether Blurt is installed; then the
   checklist of what no script can see: Settings › Developer › Enable UI Automation, the Blurt
   keyboard on with Full Access (Settings › Apps › Blurt › Keyboards), sign-in or an API key in Blurt. Exits
   non-zero naming what is missing.
2. `scripts/ios-device.sh install` — `xcodegen`, a Debug build for the phone with automatic signing
   (derived data in `$TMPDIR/blurt-device-dd-<checkout hash>`, one per checkout), then
   `devicectl device install app`. On first install, trust the developer app once (Settings › General › VPN & Device Management).
   For updates, the script waits for an unlocked phone, updates Blurt in place, then opens it
   to verify that iOS still lists the keyboard. It exits nonzero if registration is missing or
   unverified. This check does not test Full Access, typing or recording.
3. `scripts/ios-device.sh launch` — Blurt with `-BlurtDeveloperMode YES -BlurtDeviceTrace YES` (the
   engine's dictation log and the trace, both under `Library/Logs/Blurt`); any arguments you pass
   replace that. A Debug build keeps each flag's value in its defaults (`LaunchFlags`), so the hop's
   relaunch — SpringBoard, no arguments — goes on logging; `… NO` turns one off. A locked phone is
   reported plainly:
   unlock it and run `launch` again. On a fresh install, **Sign in with AssemblyAI** or **Use an API Key** (or
   `DEVICECTL_CHILD_BLURT_DEBUG_API_KEY=<key> scripts/ios-device.sh launch`, which a Debug build
   takes from its environment). Choose **Review Dictation Privacy** › **Allow**, grant microphone
   access, then tap **Open Settings**. If Blurt's page opens, go back to the main Settings screen.
   Go to **General › Keyboard › Keyboards › Add New Keyboard** and choose **Blurt**.
   Return to Blurt and check that only **Full Access** remains. Tap **Open Settings** again and
   turn on **Allow Full Access** under **Apps › Blurt › Keyboards**. Return to Blurt before using the
   keyboard and check both rows. To retest keyboard or microphone access, change the switches
   in iOS Settings and return to Blurt to verify the checklist.
4. If you chose **Finish Later**, complete the checklist in Blurt's Settings. With the session
   off, use `scripts/ios-device.sh kill blurt`, then select Blurt in Notes and tap the green mic.
   Check that tapping again inserts text without switching apps, Cancel discards it, and the Library
   imports completed dictations on reopening Blurt. Repeat with **Dictation Session** on to test
   the app-held microphone. In both modes, set a short Auto-Lock interval and dictate without
   touching the unplugged phone for longer than that interval. Check that the screen stays on
   and the last words land. Check that Auto-Lock works again after Finish, Cancel and dismissing
   the keyboard, even with a session open. Restore the original Auto-Lock interval.
   Test Hands-Free Dictation from Settings → Keyboard during a session.
   The menu uses standard links to open Words and Settings. Automatic recovery hops for
   dictation and automatic host return are development probes only.
5. `scripts/ios-device.sh pull <dir> --syslog` — Blurt's own logs under `<dir>/Logs` (none on the
   phone yet is not a failure; `trace.jsonl` is among them once the app has been launched with
   `-BlurtDeviceTrace YES`) and the phone's system log into `<dir>/device.logarchive`
   (`--last 15m` by default). `log collect` needs root, so macOS asks for an administrator
   password: the one way to run it from a script without typing a password into the terminal.
6. `scripts/ios-device.sh syslog <dir>/device.logarchive --negative` — the negative system
   predicate every run asserts: no `start recording in the background` / `561145187` / `!rec` line
   naming Blurt; exit 1 with the lines when there is one. Without `--negative` it prints Blurt's
   own lines, the system's lines about it (SpringBoard, runningboardd, audiomxd) and any refusal,
   minus the usual noise; `--last` counts back from the archive's end.

`flows` and `check` — the scripted G1–G9 flows and their per-flow predicates — are stubs until
`DeviceFlows` lands with the device gate.

## Sign in with AssemblyAI

The Mac app's sign-in, unchanged (ARCHITECTURE.md › the key and the account): the same
Connected App, redirect and xcconfigs (`App/Blurt/Config/SignIn*.xcconfig`, baked into this
app's Info.plist), the same `AssemblyAIAccount` and the same consent sheet
(`App/Blurt/Blurt/Wizard/Steps/AccountSignIn.swift`, compiled into both apps). The account
saves the connection's key where a pasted key goes, so dictation can't tell the two apart; the
keyboard receives the current dictation key only. Renewal credentials stay in the app. `DictationCoordinator` owns the account and runs its renewal, whose
clock keeps counting while iOS holds the app suspended. Pasting a key stays a way in of its own:
the first screen offers both methods. Settings explains that sign-in replaces a pasted key. A dev build can sign in to a sandbox through
the Mac's gitignored `SignIn.local.xcconfig`.

## What is still a stub

- **Returning to the host app.** After "Open Blurt" the user swipes back; iOS 26.4
  ended automatic switch-back for everyone.

### Performance diagnostics on OS 27

Debug builds of the iPhone app, keyboard and Mac app label dictation phases in Instruments
through StateReporting. On a phone, compare the listening window at rest with an active
recording and the wait for a transcript. Keep the device trace for exact press timings.

In Console, filter for subsystem `com.assemblyai.blurt` and category `Performance`. Each
MetricKit hang, crash or iOS memory-limit diagnostic adds a count for the affected app or
keyboard, build, event and phase. The count restarts with the receiving process. Check the
process column to see where iOS delivered the report after relaunch. An absent report does
not rule out termination. Only fixed labels and numbers go into the log. The apps keep no
diagnostic payload and send no reports to a server. Release builds omit the collector.

## What to verify on a phone first

The listening window's life in the background (capture keeps flowing after the
swipe back; battery over an hour); keyboard → app → back on iOS 26 and 27; the
keyboard's memory with KeyboardKit's views up and the waveform following the level; how long
the lexicon takes on a phone with thousands of contacts; and Sign in with AssemblyAI end to end
(sign in, dictate, sign out), including a renewal after the app sat suspended past its due date.
