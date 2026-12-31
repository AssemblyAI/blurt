# Blurt for iPhone and iPad

The iOS app and its keyboard share the Mac app’s engine (`Sources/BlurtEngine`).

- **Library saves text on this device.** The app uses the engine’s `TranscriptStore` for
  completed dictations, with up to five on Dictation. Search or delete them in Library.
  Search treats straight and curly apostrophes alike, so typing `can't` also finds `can’t`.
  Choose New Voice Note in Library to type or dictate several passages, edit them and save
  one entry. Discarding a draft leaves no individual takes in the Library.
  The saved archive is separate from the in-memory request context. Password fields are excluded.
- **To dictate**, tap the green mic to record directly in the keyboard. This works even with Blurt closed.
  After the first launch with microphone permission and AI consent, the app shares the dictation key in
  the device-only App Group Keychain. Full Access is required. A bundled WebKit page
  captures 16 kHz mono PCM on demand. It has no network access or access to the credential.
  Native code streams the frames through `AssemblyAITranscriber`. Tapping again stops recording,
  Cancel drops the request, and leaving the keyboard stops capture. A dictation already
  finished when the keyboard goes is saved to Library instead of inserted. One cut off by a lock,
  an app switch or closing the keyboard is saved too, and listens again if you return to its field within two minutes. If the microphone
  drops out mid-dictation, what was said so far is transcribed. If it
  fails to start, retry in place. Completed text waits in protected files until the
  app saves it in Library. If the save fails, the next successful save counts each new
  dictation once and clears its waiting file. Audio is never saved.
- **The app manages setup and imports.** Opening Blurt or showing the keyboard leaves the
  microphone off. Only a tap starts a dictation. The keyboard reads preferences and vocabulary
  from the App Group. It checks the original field before inserting text, and keeps the
  recent spoken context in memory only while the keyboard is in use.
- **The keyboard** is Blurt’s own native SwiftUI/UIKit keyboard (`BlurtKeyboard`, zero remote
  packages), using measured Apple key sizes and spacing on iPhone and full/floating/split layouts
  on iPad and iPhone Duo. The green mic sits above the keys on both devices.
  Ordinary fields open on letters, with numbers under 123.
  Email, URL, social and search fields get their own bottom rows. Number fields
  open on punctuation or a dedicated pad, including the regional decimal separator
  when requested. Switching fields refreshes the layout and Return key.
  Once setup is complete, empty English fields offer “I”, “The” and “I’m”.
  While typing, the three slots beside the mic show
  the word as typed and up to two English suggestions from the first letter.
  After Space, the keyboard predicts up to three next words from the last 16 word pieces on device.
  With Caps Lock on, completions and next words appear in uppercase.
  You can tap a completion for an all-caps word. Space keeps the spelling you typed.
  Matching contact names and text replacement shortcuts from the phone’s lexicon work too (saved key terms require Full Access).
  Tap the smiley beside 123 for emoji, then ABC to return to the keys.
  After you tap a suggestion, punctuation such as a comma or apostrophe replaces the space Blurt added.
  Space accepts the highlighted correction or completion. A short prefix like “hel”
  offers “hello” for a tap and stays “hel” on Space. Tap the quoted word to keep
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
  Mac cue pairs and includes None. Settings → Haptic Feedback turns on
  the keyboard’s haptics. See [the design guide](DESIGN.md).

## English prediction and autocorrection

The keyboard extension bundles a four-layer English Transformer in
[NextWord](BlurtKeyboard/NextWord/). It runs locally on the CPU through Core ML and works without Full Access.
The model, its word pieces and the list of real words use 4.6 MB.
The keyboard reads at most 192 nearby characters from eligible fields. The model keeps no typing history.
The model reads the words before the cursor and the letters typed so far, and spells out
whole words a piece at a time. The same scores complete a word, predict the next one and
decide whether Space corrects what was typed.
The keyboard shows the typed spelling immediately and ranks suggestions off the main thread.
Pressing Space starts a check of the preceding word. Releasing it applies a correction only
if the field, selection and surrounding text still match.
A suggestion can require a tap even when it appears in the middle slot.
Only the highlighted correction is accepted with Space. Sentence starters and the quoted
spelling are available while the model loads.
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
typechecks all four iPhone/iPad targets (`BlurtiOSCore`, `BlurtDesign`, `BlurtiOS`,
and `BlurtKeyboard`) against the Mac Catalyst frameworks with the same flags,
which catches Swift 6 isolation and `MemberImportVisibility` errors before CI does.
(It skips `BlurtiOSTests`; run `BLURT_IOS_BUILD_ONLY=1 scripts/ios-test.sh` for a fast
compile-only check that includes the test bundle.) Running
on a phone needs Xcode with a team that can provision the App Group. The ids in
`project.yml` (`com.assemblyai.blurt.iphone`, `com.assemblyai.blurt.iphone.keyboard`,
`group.com.assemblyai.blurt.iphone`) are AssemblyAI's, so they register under the AssemblyAI team;
anyone building under another team changes them locally (see Testing on a phone).

## Dependencies

One local package in `project.yml`: `BlurtEngine` (the pipeline the Mac app runs). `App/BlurtiOS`
has **zero remote SPM dependencies** — Blurt ships its own native keyboard (`BlurtKeyboard`) with
no closed-source binary or licence key, and `check.sh`'s dependency guard rejects any remote
package in `App/BlurtiOS/project.yml`.

## Design

`DESIGN.md` — the app's screens and their tokens, traced to the brand system and the Mac
app's sources; the native keyboard (`BlurtKeyboardEngine`, `BlurtKeyRows`, `KeyCapView`,
`KeyboardLayoutSpec`), the mic key and the bar; Apple's geometry as the probe measured it, the
parity runs (`scripts/keyboard-parity.sh`, `scripts/keyboard-parity-matrix.sh`) that check Blurt's
keyboard against Apple's; and the launch flags that reach the app's screens for a screenshot.

## Native keyboard invariants

- **Never override `loadView()` in `KeyboardViewController` to replace `inputView`** — doing so
  bypasses iOS 26/27 Liquid Glass rounded-corner masking and leaves white corners in dark mode.
  Keep `UIInputViewController`'s system `inputView` (`isOpaque = false`, `backgroundColor = .clear`)
  and attach a transparent `UIInputViewAudioFeedback` subview (`BlurtInputView`) plus
  `overrideUserInterfaceStyle`.
- **Accessibility traits on key views:** apply `.accessibilityAddTraits(.isKeyboardKey)` and
  `.accessibilityRemoveTraits(.isButton)` **after** `.accessibilityAction` so SwiftUI doesn't
  re-add `.isButton` and hide keys from XCUITest's `app.keys`.
- **In-row globe long-press:** keep `NextKeyboardOverlay` (transparent `UIButton` wired to
  `UIInputViewController.handleInputModeList(from:with:)`) so holding the globe opens iOS's
  keyboard switcher menu.
- **Core ML / `BlurtiOSCore` hot paths:** use `Accelerate` (`vImage`/`vDSP`) and
  `MLPredictionOptions.outputBackings` rather than unoptimized Swift loops or per-call `IOSurface`
  allocations — `BlurtiOSTests` runs at `-Onone` with coverage and sanitizer instrumentation, where
  a plain loop blows CI's job timeout.
- **`JSContext` Promise microtasks in `KeyboardCueTests`:** `JSContext` drains microtasks only
  between `evaluateScript` calls, so split multi-step Promise chains into separate calls.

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
contract, the keyboard's model and rules, the voice state, term packs and Library imports — and
plays the part `BlurtEngine` plays for the Mac shell: no SwiftUI, views or native capture APIs. The
app (`BlurtiOS/Sources`) and the keyboard (`BlurtKeyboard/Sources`) are the UI on top of it, drawn
with standard SwiftUI controls. **`BlurtDesign/`** provides the generated tokens, shared palette,
wordmark and the label layout for long accessibility text.

Each `KeyboardModel` owns at most one `KeyboardRecording`. The first audio frame starts
the [Dictation preview](https://assemblyai.com/docs/dictation/live-preview) session. The keyboard
shows the latest words in a fixed space. Drafts are never inserted, saved or used as prompt context.
Preview adds a session-time charge. The checkmark ends audio input and lets the request finish. Cancel stops the
recorder and discards the request. Dismissal and host departure stop the recorder, save what was
said and leave a `PausedDictation`, which `resumeDictation()` picks up in the same field. Only the original nonsecure
document can receive an insertion. `KeyboardLexicon` refreshes the word list independently.

It is a static framework, so the app and the keyboard each link their own copy beside the
engine's, and its API is `package` (one `SWIFT_PACKAGE_NAME` across the project), not `public`:
nothing outside this project can see it, and periphery still reports what nothing uses. The
keyboard's keys and bar match Apple's light and dark system palettes (`BlurtTint` in
`BlurtKeyboard/Sources` supplies the two brand tints — green signal and orange notice).

## Unit tests

`scripts/ios-test.sh` runs `BlurtiOSTests` on a simulator (CI's `ios-build` job runs it after
the build). The tests exercise the recorder with a fake microphone, a stub transcriber and
a fake text field. They cover explicit start, finish, cancel, leaving the keyboard, secure
fields, insertion, undo, Library imports, shared settings, styles, suggestions and layout.
The engine's own tests stay in `swift test`.

The tests run in parallel. Nothing reaches the App Group through a global: `SharedStore` is handed
to every type that reads it (`.live` only in `BlurtiOSApp` and the keyboard's
`KeyboardViewController`), and each test builds its own with `SharedStore.scratch()` — a suite of
its own, its Darwin signals under its own prefix — so no test sees another's records or hears its
signals. Tests also inject isolated app defaults.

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

The simulator supports the App Group. Use the same keyboard recording path on a phone
and in the simulator. The unit tests use an injected recorder.

```bash
scripts/ios-sim.sh                          # generate, build, boot, install, grant mic, launch
scripts/ios-sim.sh --screenshot shot.png    # …and capture the screen
BLURT_SIM_DEVICE="iPad Pro 13-inch (M5)" scripts/ios-sim.sh
```

Xcode 27 replaced Simulator.app with Device Hub (`Xcode.app/Contents/Applications/DeviceHub.app`),
which the script opens; turn off its **Always simulate hardware keyboard** setting (Device Hub →
Settings…) or no on-screen keyboard ever appears. If the software keyboard still stays minimized
offscreen in automated runs, write both keys in **`com.apple.keyboard.preferences`** (not
`com.apple.Preferences`, and never run `defaults find` inside `simctl spawn`, which can hang):

```bash
xcrun simctl spawn "$UDID" defaults write com.apple.keyboard.preferences AutomaticMinimizationEnabled -bool NO
xcrun simctl spawn "$UDID" defaults write com.apple.keyboard.preferences HardwareKeyboardLastSeen -bool NO
```

In **Settings › General › Keyboard › Keyboards**, tap **Add New Keyboard** and choose **Blurt** (if
you add `com.assemblyai.blurt.iphone.keyboard` via `defaults write -g AppleKeyboards`, shut down and
reboot the simulator so `kbd` reloads it). Then go to **Settings › Apps › Blurt › Keyboards** and
turn on **Allow Full Access**. Complete the setup checklist in Blurt. In Notes, hold the globe key,
pick Blurt and tap the mic. The keyboard's crash logs, if any, land in
`~/Library/Logs/DiagnosticReports/BlurtKeyboard-*`, and
`xcrun simctl spawn booted log show --last 5m --predicate 'process == "BlurtKeyboard"'` shows its
console.

**Simulator & XCUITest quirks on iOS 27.3:**

- When `xcrun simctl io "$UDID" screenshot` hangs waiting on screen surfaces, capture screenshots
  inside XCUITest (`XCUIScreen.main.screenshot()` + `XCTAttachment`) and export them with
  `xcrun xcresulttool export attachments`.
- Fresh iPad simulators show a one-time `"Quickly Change Keyboards"` (`"Continue"`) banner and may
  expose the globe under `app.keys["Next keyboard"]` rather than `app.buttons["Next keyboard"]`.
- `KeyboardMenu` `Link` rows expose as `.link` (not `.button`) in iOS 27.3 XCUITest, Settings
  switches respond reliably to right-edge taps, and `performAccessibilityAudit` can emit false
  `Contrast failed` findings on standard Liquid Glass toolbar buttons on iOS 27.3 beta (compare
  against iOS 26.5 when verifying).
- `scripts/ios-device.sh install` waits for the physical iPhone to be unlocked and exits 1 if it
  stays locked.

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
3. `scripts/ios-device.sh launch` opens Blurt. On a fresh install, **Sign in with AssemblyAI** or **Use an API Key** (or
   `DEVICECTL_CHILD_BLURT_DEBUG_API_KEY=<key> scripts/ios-device.sh launch`, which a Debug build
   takes from its environment). Choose **Review Dictation Privacy** › **Allow**, grant microphone
   access, then tap **Open Settings**. If Blurt's page opens, go back to the main Settings screen.
   Go to **General › Keyboard › Keyboards › Add New Keyboard** and choose **Blurt**.
   Return to Blurt and check that only **Full Access** remains. Tap **Open Settings** again and
   turn on **Allow Full Access** under **Apps › Blurt › Keyboards**. Return to Blurt before using the
   keyboard and check both rows. To retest keyboard or microphone access, change the switches
   in iOS Settings and return to Blurt to verify the checklist.
4. If you chose **Finish Later**, complete the checklist in Blurt's Settings. Verify that
   opening Blurt leaves the microphone off. Run `scripts/ios-device.sh kill blurt`, then
   select Blurt in Notes or Messages. Check that the keyboard opens idle. Tap the green mic,
   speak and tap the checkmark. Verify insertion without switching apps. Repeat with Cancel
   and with keyboard dismissal, waiting over two minutes before returning to the field. The
   microphone should turn off each time. Check that only
   completed dictations appear in the Library when you reopen Blurt.
   Set a short Auto-Lock interval and dictate in another app without touching the unplugged
   phone until it locks. Unlock it and check that the keyboard listens again by itself. Speak, tap
   the checkmark and check that the words from before and after the lock are inserted together and
   saved as one Library entry. Repeat with the side button. Then lock mid-dictation, unlock into a
   different field and check that the microphone stays off and the words are in the Library. The
   `KeyboardResume` log category says why a dictation wasn't resumed. Restore the original
   Auto-Lock interval.
5. `scripts/ios-device.sh pull <dir> --syslog` collects the system log in `<dir>/device.logarchive`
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
app's Info.plist), the same `AssemblyAIAccount` and the same system consent sheet
(SwiftUI's `webAuthenticationSession`, opened by `AccountButton.swift` here). The account
saves the connection's key where a pasted key goes, so dictation can't tell the two apart; the
keyboard receives the current dictation key only. Renewal credentials stay in the app. `DictationCoordinator` owns the account and runs its renewal, whose
clock keeps counting while iOS holds the app suspended. Pasting a key stays a way in of its own:
the first screen offers both methods. Settings explains that sign-in replaces a pasted key. A dev build can sign in to a sandbox through
the Mac's gitignored `SignIn.local.xcconfig`.

## Performance diagnostics on OS 27

Debug builds label keyboard dictation phases in Instruments through StateReporting.
Compare idle, microphone startup, recording and the wait for a transcript.

In Console, filter for subsystem `com.assemblyai.blurt` and category `Performance`. Each
MetricKit hang, crash or iOS memory-limit diagnostic adds a count for the affected app or
keyboard, build, event and phase. The count restarts with the receiving process. Check the
process column to see where iOS delivered the report after relaunch. An absent report does
not rule out termination. Only fixed labels and numbers go into the log. The apps keep no
diagnostic payload and send no reports to a server. Release builds omit the collector.

## What to verify on a phone first

Check the keyboard's memory while the waveform follows the level, how long
the lexicon takes on a phone with thousands of contacts; and Sign in with AssemblyAI end to end
(sign in, dictate, sign out), including a renewal after the app sat suspended past its due date.
