# Blurt for iPhone — design

The iPhone app uses system navigation, controls, type styles and semantic colours.
The green accent, waveform and wordmark identify Blurt. The keyboard uses KeyboardKit’s
free core to keep familiar typing behaviour, including shift, delete, symbol pages,
cursor drag and input clicks. Blurt opens on letters with a menu and Start above the keys.

Use [Apple’s Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/)
for the app and `Design/apple-geometry-<profile>.json`
for the keys — Apple's keyboard as the probe measured it, the oracle the
parity run reads Blurt's keyboard against; `Design/tokens.json` for every
value the app's screens and the keyboard's own parts draw with. From the
tokens, `scripts/design-tokens.swift` writes `BlurtDesign/DesignTokens.swift`
(what the views read), the tables in this file marked `tokens:begin` /
`tokens:end`, the app's asset-catalog colour sets, and the Mac app's
`AccentColor`. The Mac compiles `DesignTokens.swift` too, so its brand
palette (`Branding/BlurtBrand.swift`) is these tokens as well. Edit the JSON, run
`scripts/design-sync.sh`, commit; `check.sh` runs `design-sync.sh --check`
and fails on drift or on a design literal in a view (`// literal-ok:
<reason>` for a genuine derivation).

## Reproducing it

The keyboard is captured as it runs — the extension in its own process, over
a bare text field in the app (`-BlurtProbeField light|dark`, debug builds
only, `BlurtiOS/Sources/KeyboardProbeView.swift`) — never from a preview,
since a preview cannot vouch for what the host does to an extension. The
`BlurtiOSProbe` UI tests drive it (XCTest, the one allowed use of it; its
own scheme, never in the app's test run or the periphery scan), and four
scripts run them:

```bash
scripts/keyboard-parity.sh [--out .build/design/parity]
    # Apple's keyboard and Blurt's on one simulator, every key's frame on both faces; prints each key's
    # dx/dy/dw/dh against Apple's, the rows' edges and the keyboard's bottom, and fails past
    # BLURT_PARITY_TOLERANCE (0.5 pt); a screenshot of each keyboard beside the JSON, for what a frame
    # cannot say (the caps' colour, the radius, the legend)
scripts/apple-geometry.sh [--profile glass-402|classic-390|classic-375]
    # Apple's keyboard alone → Design/apple-geometry-<profile>.json, the simulator's device, os, runtime
    # and scale recorded: the oracle; BLURT_SIM_RUNTIME=18.6 BLURT_SIM_DEVICE="iPhone 16e (18.6)" for a
    # classic profile
scripts/ios-keyboard-shot.sh [--face light|dark] [--out FILE.png]
    # one screenshot of the real keyboard over the field
scripts/ios-keyboard-flows.sh [--face light|dark] [--out DIR]
    # the keyboard used, with the app listening: Start beside the menu, letters on arrival,
    # letters typing, a word highlighted and added, the term field, a dictation started and stopped,
    # the globe away and back, put away and brought back — one FLOW-OK / FLOW-FAIL line and a
    # screenshot per step, a sheet per face, under .build/design/flows/<face>/
scripts/design-sync.sh [--check]   # tokens.json → DesignTokens.swift, these tables, the colour sets
```

Blurt must be enabled as a keyboard on the simulator once by hand (Settings
→ General → Keyboard → Keyboards → Add New Keyboard), and Device Hub's
"Always simulate hardware keyboard" must be off, or no keyboard ever comes
up. The capture device is the iPhone 18 Pro (402 pt, 3×), pinned in
`scripts/ios-sim.sh`. The classic generation's leg runs on an iOS 18
simulator (`BLURT_SIM_RUNTIME=18.6 BLURT_SIM_DEVICE="iPhone 16e (18.6)"`
before any of the four; `scripts/ios-lib.sh` keeps the pick to that runtime
and reads the device type's scale), which Xcode 27's downloader has refused
so far (`xcodes runtimes install "iOS 18.6"`: "iOS 22G86 is not available
for download", 18.5 and 18.4 the same), so that leg has not run yet.

The `BlurtiOSProbe` scheme also includes `AppNavigationProbe`. Run it on a
fresh iPhone simulator to check the app without signing in or starting audio.
It checks navigation, contrast, clipping and hit regions. For scrollable screens
it compares row heights at standard and maximum text sizes in separate launches,
scrolling each row into view. This keeps offscreen rows in the test when a live
resize would remove them from the list’s accessibility tree.

The app's own screens render from a launch argument, so a screenshot
can open directly with `-BlurtSettings` or `-BlurtKeepOpen`.

```bash
BLURT_LAUNCH_ARGS="-BlurtSettings" scripts/ios-sim.sh --screenshot settings.png
BLURT_LAUNCH_ARGS="-BlurtKeepOpen" scripts/ios-sim.sh --screenshot keep-open.png
```

## The two faces

The keyboard follows the field it is typing into, as the iPhone's does:
KeyboardKit reads the host's appearance into its context (`colorScheme`)
and draws Apple's light keyboard or Apple's dark one — the keys, their
legends, the callouts and the bar all in KeyboardKit's own colours
(`Color.keyboardButtonBackground`, `keyboardButtonForeground`,
`keyboardDarkButtonForeground` and `keyboardButtonShadow`, each `for:` the
scheme). Blurt paints none of it. Two brand colours stay on the keyboard,
each in the scheme's own version (`BlurtTint`): the **signal** green — the
mic while recording, the caret, a saved term's check, the chip's + — and the
**notice** orange for a failure. Status text uses the keyboard legend colour. They are the whole of
the brand's two faces now, one row each; `DesignTokensTests` pins them to
the brand (green as the signal, orange as the notice):

<!-- tokens:begin themes -->

| Face    | Signal    | Notice    |
| ------- | --------- | --------- |
| `light` | `#01762F` | `#E67F36` |
| `dark`  | `#32C875` | `#E67F36` |

<!-- tokens:end themes -->

**The face is read once the host has it.** The host's traits arrive on their
own schedule: the controller tells the model in `viewIsAppearing` (after
`viewWillAppear`), never from a trait-change registration — that callback
runs inside the host's layout pass, and a model change made there left the
mic's drawing uncommitted in Messages (nothing drew, every time; the probe
app never fires it). The keyboard's height and surface are KeyboardKit's;
whether the host's own material matches the keys it draws is what the two
screenshots the parity run leaves beside its JSON are for, since a frame
cannot say. `scripts/ios-keyboard-shot.sh` and the `MessagesKeyboardShot`
UI test capture the real keyboard in the app and in Messages.

The app follows the phone’s appearance. Its controls inherit the generated
`AccentColor` and the launch screen uses `Page`.

## Apple's geometry, measured

KeyboardKit draws the keys, so no token of Blurt's decides a cap's width on
its own; what Blurt decides is that the result is Apple's, and that is
measured, never assumed. KeyboardKit's layout configuration
(`KeyboardLayoutConfiguration`, set beside the layout in
`BlurtKeyboard/Sources/Shared/KeyboardLayout+Blurt.swift`) carries the row
height, the keys' insets, the corner radius and the keyboard's edges, and
`scripts/keyboard-parity.sh` checks what KeyboardKit draws from them against
Apple's keyboard on the same simulator. The numbers themselves live in the
geometry JSON and in The two processes, not in this prose.

Two probes share one reader (`BlurtiOSProbe/KeyboardMeasure.swift`): the app
launches on `-BlurtProbeField light|dark`, a bare text field takes a
keyboard, and the test reads every key's frame on both faces and attaches
the record beside a screenshot. `AppleKeyboardProbe` reads the system
keyboard (XCUITest's one `Keyboard` element); `BlurtKeyboardProbe` reads
Blurt's the same way — a custom keyboard has no such element, only its
controls, so the keys are the keys and buttons in the bottom of the window
(KeyboardKit's keys carry the keyboard-key trait; the host's own globe and
dictation button are left out) and the keyboard's frame is their union.
`scripts/keyboard-parity.sh` runs both and prints each key's dx, dy, dw and
dh against Apple's, matched under the two keyboards' names (`shift` for `⇧`,
`more` for `123`, and so on), the rows' edges and the keyboard's bottom,
and fails on anything over `BLURT_PARITY_TOLERANCE` (0.5 pt). The oracle is
Apple's keyboard on that simulator, so a new iOS is measured, not assumed.

`scripts/apple-geometry.sh` runs the Apple probe alone and writes what it
found as `Design/apple-geometry-<profile>.json`, one file per profile with
the simulator's device, os, runtime and scale in it. XCUITest reports touch
cells, which tile a row with no gaps, so the caps themselves — widths, gaps,
height, the corner radius fitted to the top-left inset, the band above the
keys and the margin under them — are read off the screenshot by
`scripts/design-diff.swift measure`. The files are the measurement's record
and the numbers the layout configuration answers to; `AppleGeometryTests`
(`BlurtiOSTests/AppleGeometry.swift`) checks that each parses at the
width its name says with every number the probe reads, and that it says
whether a phone measured it:

| Profile   | Simulator                                                                                             | State                                                                                                                                                                                                                                                                                                                                                                                                                         |
| --------- | ----------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `glass`   | iOS 26 and later: the host's keyboard container around the keyboard (`apple-geometry-glass-402.json`) | measured on the iPhone 18 Pro, iOS 27, at 402 pt; the dark face identical                                                                                                                                                                                                                                                                                                                                                     |
| `classic` | iOS 18 through 25 (`apple-geometry-classic-390.json`, `-375.json`)                                    | **unmeasured** (`unmeasured: true` in the files: the plan's numbers, never Apple's) until an iOS 18 runtime installs — Xcode 27's downloader refuses every iOS 18.x runtime; `scripts/apple-geometry.sh --profile classic-390` on an "iPhone 16e (18.6)" (3×, Face ID) and `classic-375` on an "iPhone SE (3rd generation) (18.6)" (2×, a globe in the keyboard) replace them, and then the parity run on the same simulators |

## The mic's place

Start is the only dictation button. It sits on the right of a 44 pt toolbar with
the keyboard menu on the left. The bottom row keeps the standard space bar.
Ordinary fields open on letters. The 123 key opens numbers and the
symbol key opens additional punctuation. A dedicated pad requested by the
host stays a pad. There is no placement preference.

## Keys

KeyboardKit's, as Apple draws them: the caps, their colour and corner, the
press, the callouts, shift and caps lock, delete and its repeat, 123 / #+= /
ABC turning the pages, the space bar's hold moving the cursor
(`spacebarLongPressBehavior` = `.moveInputCursor`, after `motion/space-hold`
0.15 s rather than KeyboardKit's half second — just past a tap, so a tap
still types a space) and the input clicks.
The case is KeyboardKit's rule too — uppercase at a sentence's start in a
field that capitalizes sentences, lowercase after the first letter, shift
for one letter — and the layout follows it: `BlurtKeyboardView` observes
the context and rebuilds `KeyboardLayout.blurt` on every change, because
a layout handed over once kept the uppercase letters the keyboard came up
with and typed them (the flows' case check, on a field launched with
`-BlurtProbeSentences`).
The free core’s emoji switcher and spelling service stay off. Blurt uses UIKit’s
`UITextChecker` for English spelling and completion on the device. The toolbar shows
up to two choices. Tap a completion to insert it, or press Space to accept a
highlighted correction. Tap the quoted word to keep it, or press Backspace
immediately after a correction to restore it. The active document, selection
and cursor context must still match before a suggestion can replace text.
Password fields, identifiers, fields with correction disabled and the term editor
are excluded. With Full Access, saved key terms are protected. A matching
single-word name appears first with its saved capitalization. Otherwise, a
completion gets priority over a weak spelling guess.

The bar's keys are Blurt's, and they are not caps: the +, the × and the ✓
are one glyph key (`GlyphKey`) — a `size/glyph` SF Symbol in a `glyph/hit`
square (44 pt, the HIG's), lightening `opacity/press-brighten` while the
finger is on it (`KeyPressStyle`; a gesture state, so a touch the system
takes away unlights it too), in the legend colour of Apple's keyboard
(`BlurtTint.legend`). The chip and the term field take a key's own cap
colour and its hairline (`BlurtTint.field`, `BlurtTint.edge`) at the brand's
input corner (`term/radius`). The chip acts on release and only under
`KeyboardInteraction.tapTravel` (12 pt) of travel, so a swipe that started
on it adds nothing (tested).

Type on the keys is KeyboardKit's: Apple's letters and labels at Apple's
sizes. Blurt's own text — the status line (`size/style`), the term and the
chip (`size/term`) — is the system face at fixed point sizes, as the system
keyboard's is; no Dynamic Type:

<!-- tokens:begin type -->

| Token               | Value      | Swift                        | Use                                              |
| ------------------- | ---------- | ---------------------------- | ------------------------------------------------ |
| `size/chevron`      | `11`       | `Typography.sizeChevron`     | the style chip's chevron                         |
| `size/glyph`        | `17`       | `Typography.sizeGlyph`       | the +, × and ✓                                   |
| `size/style`        | `15`       | `Typography.sizeStyle`       | the keyboard status line and style names         |
| `size/style-icon`   | `13`       | `Typography.sizeStyleIcon`   | the style icon and the check on the active style |
| `size/term`         | `17`       | `Typography.sizeTerm`        | the key-term field                               |
| `weight/chevron`    | `semibold` | `Typography.weightChevron`   | —                                                |
| `weight/glyph`      | `medium`   | `Typography.weightGlyph`     | —                                                |
| `weight/style`      | `medium`   | `Typography.weightStyle`     | —                                                |
| `weight/style-icon` | `semibold` | `Typography.weightStyleIcon` | —                                                |
| `weight/term`       | `regular`  | `Typography.weightTerm`      | —                                                |

<!-- tokens:end type -->

The app uses the system’s Dynamic Type styles. At large text sizes statistics stack
and preset instructions wrap. The keyboard
keeps the measured height of its rows and bar. Check both the default size and AX XXXL.

## The mic key

Start and Finish occupy the same 112 × 44 pt capsule. A second tap at the
same point finishes dictation. Cancel is a 44 pt circle. During
startup the keys give way to Blurt’s green waveform and a status label.
A timer signals live recording. The bar count, spacing and heights use the Mac overlay’s `MeterBarRow`
envelope and live microphone level. Reduce Motion removes the idle sweep and
interpolation. Transcription stops the meter and keeps the waveform green.
The left button cancels. Finish inserts the words.
Transcription hides the timer and keeps Cancel available.
After the release acknowledgement, × targets the ID of the transcription on screen.
A late cancel cannot end a new dictation.

Both recording paths play the Mac’s cue pair. Settings → Dictation Sound
selects a voice from the same catalog, previews both sounds, and includes None.

When the app has no live session, an explicit press can start a standalone
recording in the keyboard. This requires Full Access, microphone permission,
current AI consent and the shared Keychain credential. The keyboard opens a
local WebKit page with networking disabled. The first audio frame starts the
meter and upload. The start sound plays on the same audio graph to avoid
interrupting the microphone. A five-second startup timeout offers a retry in place.
Finish closes the mic immediately. Cancel also retires the upload. Leaving
the keyboard ends standalone capture. Only the original nonsecure document
can receive the result. The app imports completed text and duration on
activation. The command protocol below applies to live app sessions.

The press is a zero-distance drag on the button, routed by `BlurtActionHandler`
(a `StandardKeyboardActionHandler`): finger down is `KeyboardModel.micDown`
and finger up — on the key or off it — `micUp`. The key is a signal
(`PressHandshake`): the first finger down sends the press and the dictation
starts, with nothing waited for. A tap's lift sends nothing, and the next
finger down sends the stop the moment it lands. A hold — a finger down for
`PressHandshake.defaultHoldThreshold` 350 ms or more — is push-to-talk: its
lift sends the stop the instant the finger is off the key, and the words
are on their way. The only other thing a lift does is the hop that opens
Blurt after a refused press. The key clicks on the press as every key does;
the dictation's own haptics are in the table. A stop asked for while the
press is still unanswered (a second tap, or a hold lifted before the engine
has the mic — it drops one before it records) is held and sent the moment
the dictation has its id. Every phase the app publishes carries the id of
the keyboard command it last took (`PhaseSnapshot.command`), and the
keyboard settles its gate only for a phase that answers the press it is
waiting on — the previous dictation's notice landing a moment after a new
press used to reset the gate and turn the next tap into a second press
instead of the stop. An in-flight phase with the app gone (killed, the mic
taken) reads as idle, a notice is never replayed once its dwell ran out, and
a keyboard that comes up without Full Access starts from idle with the gate
reset. `KeyboardModelFuzzTests` drives the model through ten thousand random
event sequences and checks these invariants after every one.

Delete is KeyboardKit's, one character like any key, right after a
dictation too. The handler tells the model when a key edited the host's
text (`hostEdited`), so the chip follows the text at once rather than on
the host's next notification.

## The bar above the keys

The toolbar takes the height of the system suggestion bar. A setup or error
message in the middle also opens the relevant recovery path. A selection
offers a quick-add chip. The menu replaces the keyboard in place. Close sits
where the menu button was and restores the same page. Open Blurt is always
available. Full Access enables Add Key Term and, when there are choices, Writing Style. Adding a term switches to
letters for editing and restores the previous page on dismissal.

## Pick a style from the keyboard

Writing Style replaces the menu with a vertical list of styles and a checkmark on the active one.
The option appears while idle if there is a style besides Default.

A pick is **sticky**: it is the active style from the next dictation on, the
same choice as the Writing Style list, until either changes it.
Back returns to the menu. Close or a selection returns to typing.

The keyboard can't reach the app's styles — the app keeps them in its own
defaults, where the engine reads them at every press — so two records in the
App Group carry them (`StyleSync`). The app publishes the styles' names and
the active one (`StyleMenu`, `styleMenu`, signal `styles`) at launch and
whenever its defaults change. Standalone recording reads profile instructions from the
separate keyboard preferences snapshot. The keyboard
writes its pick (`StyleChoice`, `styleChoice`, signal `styleChoice`) and
shows it at once; the app applies it to its own defaults on the signal, and
again as a press arrives, so the pick can't land after the press it was made
for. Applied, the pick is cleared, so a later change on the home screen is
never undone by a stale one.

## Quick-add key term

The most-asked-for thing: Blurt mishears a niche word, and the fix has to take
seconds, inside the app you're typing in, never a trip to Settings. Use the menu or select a word.

**Highlight a word, tap once.** Select a word (or a short phrase) in your text
and the toolbar offers **Add to Dictionary** with a trailing plus
(`AddTermKey`, `KeyboardModel.selectedTerm`). One tap saves the word to
Blurt’s key terms without changing the text. The button shows Added and a
checkmark for 1.2 s, then disappears even though the host may
keep the word highlighted for as long as you leave it (a chip that stayed
with the highlight read as stuck; `dismissedSelection`, tested). Only that
word's chip: another word highlighted within the 1.2 s keeps its own. A word
already in the list shows In Dictionary and a checkmark, so selecting anything
tells you whether Blurt has it; a tap on that ✓ dismisses the chip. Highlight
another word and the chip is back for it. The selection is read off the host
field on every change (`selectionDidChange`, `textDidChange`); what counts as
a word is trimmed, one line, at most 48 characters, with no comma — the list
is stored comma-separated, so a comma would split it in two (`termCandidate`,
tested; the term field drops a typed comma, `termType`) — and only with Full Access, since the list lives in the App Group.
**At the cap** — 100 terms, `KeyTerms.termCap`, the most a dictation sends,
the user's own first — a new word is refused, by the chip and the field
alike: nothing is saved, an error haptic, and the status line says "Key terms
full — remove some in Blurt" for 2.5 s (`termListIsFull`,
`KeyboardModel.termsFullDwell`, tested); a ✓ there would claim a word no
dictation sends. A list already past the cap (an import may take it there)
is left as it is. The button fits between the menu and Start. **Hold the
chip** (0.6 s, the system's long press, so a touch the system takes away
never opens it) to open the field with the word in it instead — for the case
below.

**Type it.** Choose Add Key Term from the menu (or hold the chip) and the bar
becomes the field — × · what you type · ✓ — pre-filled with the selection if
there was one, and the keys type into it, not the host
(`BlurtActionHandler.routeToTerm`: characters, space and return on the
release KeyboardKit acts on, delete on its press and its repeat; shift and
the page keys fall through, so the pages still turn). A dictation in flight
is closed first: from the plain + a recording is released and the words
still land; from a highlighted word it is cancelled, since a result replaces
the selection and would land over the very word being fixed (tested). Shift
is on for the first letter and after a space (`termWantsUppercase`; the
controller sets KeyboardKit's case from it on every text change, because
KeyboardKit re-reads the host's sentence otherwise and the term's rule must
win). Type the right spelling; return or ✓ saves. The term goes into Blurt's
key terms (`BlurtKeyTerms` in the App Group, the AssemblyAI SDK's `KeyTerms`
rules: trimmed, deduplicated case-insensitively) and rides `keyterms_prompt`
on the very next dictation. If it began as a selection and you changed it,
the misheard word in your text is replaced with what you typed — only while
that highlight still stands where it was (a host can report a selection a
moment after the cursor moved, and inserting then would put the word in
twice). A success haptic, and the + shows a check for 1.2 s.

× or an empty save leaves the mode, and so does the keyboard going away. A
hardware keyboard types past the on-screen keys into the app's field; while
the term field is open a short run that appears there right after where the
cursor was is moved into the term and taken back out of the field — one
character at a time, as a key types; a block (a paste, the system's own
dictation under the keyboard) is never typing and stays — and never when the
field opened over a highlighted word, since collapsing that highlight grows
the text before the cursor by exactly the word (tested). The
list itself is edited in Settings → Transcription, which shows the count
against the request's cap of 100 terms.

## Sharing key terms

Words → Key terms → **Share key terms** puts the list in the share
sheet as a `.blurtterms` file (JSON — `name`, `from`, `terms`; a declared
document type, `com.assemblyai.blurt.terms`) with the words as the message text. A
tap on the file in Messages opens Blurt with "Add N key terms?": every term
ticked, untick any, Add merges the rest without duplicates. A
`blurt://terms?add=a,b,c&name=…&from=…` link does the same (`TermPack`,
`ImportTermsView`). A pack is refused over 64 KB, past 100 terms or with a
term, name or sender over 80 characters.

## Adapting to the phone's own keyboard settings

Nothing to configure, and nothing of Blurt's to get wrong: KeyboardKit reads
the host field into its context and draws what Apple would. The return key
says what the field asks — send, search, go, done, next, join — and `return`
otherwise (`returnKeyType`); a number or phone field opens on the keyboard
type it asks for, the number pad among them; capitalisation follows the
field's `autocapitalizationType`; the face follows its `keyboardAppearance`;
the globe appears only when iOS says the keyboard needs one
(`needsInputModeSwitchKey`). The letter rows are English —
`KeyboardApp.blurt` names the one locale — so QWERTY on every phone; the
other locales' layouts are KeyboardKit Pro's and out of scope.

## Hands-free

Off by default — a session comes on whenever Blurt is opened, so on by
default would record whenever a Blurt keyboard came up after, without a tap —
with a toggle in Settings → Keyboard: a dictation starts the moment the
keyboard comes up in a text field — the same synthetic tap through the
engine's gate, so it latches and the next tap of the mic stops it. Only when
the app is listening and nothing is in flight; otherwise the mic sits dimmed
and the first tap opens Blurt. When the keyboard leaves the screen with a
dictation it started, it releases a recording (the words still land, on the
clipboard if no keyboard is there) and cancels anything earlier. The
keyboard reads the toggle the next time it comes up.

## Tokens (`Design/tokens.json` → `BlurtDesign/DesignTokens.swift`)

The brand's colours, as the design system defines them and as the phone
uses them. `BlurtBrand` keeps a few of the Mac's names as aliases.

<!-- tokens:begin brand -->

| Token               | Value     | Swift                    | Use                                                                        |
| ------------------- | --------- | ------------------------ | -------------------------------------------------------------------------- |
| `black`             | `#000000` | `Brand.black`            | —                                                                          |
| `card`              | `#EBE8E8` | `Brand.card`             | the warm card fill; the paper theme's surface                              |
| `card-border`       | `#DEDBDB` | `Brand.cardBorder`       | the card's hairline; the paper theme's modifier key                        |
| `cobolt`            | `#3923C7` | `Brand.cobolt`           | AssemblyAI's primary violet: the drop, never a key or a surface            |
| `green/100`         | `#CCE4D5` | `Brand.green100`         | the design system's UI-and-code green fill (unused on the phone yet)       |
| `green/200`         | `#99C8AC` | `Brand.green200`         | the design system's UI-and-code green highlight (unused on the phone yet)  |
| `green/400`         | `#67AD82` | `Brand.green400`         | the brand hue lifted for dark chrome: the meter, the ring, the wave on ink |
| `green/500`         | `#32C875` | `Brand.green500`         | Blurt green on dark iPhone surfaces with ink lettering                     |
| `green/700`         | `#01762F` | `Brand.green700`         | the wordmark green, light chrome (the app's accent in light)               |
| `green/mist`        | `#DBF5E6` | `Brand.greenMist`        | the pale green the orb lightens into                                       |
| `ink`               | `#1D1B16` | `Brand.ink`              | the brand ink: the Mac pill's body, the ink theme's surface                |
| `ink/600`           | `#3A362F` | `Brand.ink600`           | the Mac's dark card border                                                 |
| `ink/700`           | `#33302A` | `Brand.ink700`           | an ordinary key on ink, one step up                                        |
| `ink/800`           | `#26231E` | `Brand.ink800`           | a modifier key on ink; the Mac's dark card fill                            |
| `neutral/300`       | `#D2D1D0` | `Brand.neutral300`       | black-100: the lightest warm grey                                          |
| `neutral/500`       | `#A5A4A2` | `Brand.neutral500`       | black-200: mono labels on the dark face                                    |
| `neutral/700`       | `#777673` | `Brand.neutral700`       | black-300: muted text and mono labels on the light face                    |
| `neutral/900`       | `#4A4945` | `Brand.neutral900`       | black-400: body text on the light face                                     |
| `orange`            | `#E67F36` | `Brand.orange`           | the error word and ring, cancel, the Full Access note; never a red body    |
| `paper/200`         | `#ECEBE5` | `Brand.paper200`         | neutral-100: the light face's surface                                      |
| `paper/300`         | `#DAD7CB` | `Brand.paper300`         | neutral-200: a modifier key on the light face                              |
| `paper/400`         | `#C7C3B2` | `Brand.paper400`         | neutral-300: hairlines and field borders on the light face                 |
| `paper/page`        | `#FDFCF8` | `Brand.paperPage`        | the design system's page: the app's light ground                           |
| `paper/tint`        | `#F5F3EB` | `Brand.paperTint`        | the warm off-white one step in: light cards, dark legends                  |
| `violet/iris`       | `#887BDD` | `Brand.violetIris`       | the orb gradient's upper violet stop                                       |
| `violet/lavender`   | `#D7D3F4` | `Brand.violetLavender`   | the orb's lightest violet: its top and the gradient's ends                 |
| `violet/periwinkle` | `#B0A7E9` | `Brand.violetPeriwinkle` | the orb's mid violet: the drop's halo                                      |
| `warm-white`        | `#F2EEE6` | `Brand.warmWhite`        | key legends on ink: warm white on warm ink                                 |
| `white`             | `#FFFFFF` | `Brand.white`            | —                                                                          |

<!-- tokens:end brand -->

The app's catalog colours (`app/*`), each a light/dark pair the generator
also writes into the asset catalog's colour sets; the keyboard's own colours
are KeyboardKit's (The two faces, above):

<!-- tokens:begin keyboard -->

| Token                   | Value                                   | Swift                         | Use                                                                                           |
| ----------------------- | --------------------------------------- | ----------------------------- | --------------------------------------------------------------------------------------------- |
| `app/accent-dark`       | `#32C875` (`brand.green/500`)           | `Keyboard.appAccentDark`      | the catalog's AccentColor in dark                                                             |
| `app/accent-light`      | `#01762F` (`brand.green/700`)           | `Keyboard.appAccentLight`     | the catalog's AccentColor in light: Blurt green, the one accent every screen and the CTA take |
| `app/card-border-dark`  | `#3A362F` (`brand.ink/600`)             | `Keyboard.appCardBorderDark`  | the catalog's CardBorder in dark                                                              |
| `app/card-border-light` | `#C7C3B2` (`brand.paper/400`)           | `Keyboard.appCardBorderLight` | the catalog's CardBorder in light                                                             |
| `app/card-fill-dark`    | `#26231E` (`brand.ink/800`)             | `Keyboard.appCardFillDark`    | the catalog's CardFill in dark                                                                |
| `app/card-fill-light`   | `#F5F3EB` (`brand.paper/tint`)          | `Keyboard.appCardFillLight`   | the catalog's CardFill in light                                                               |
| `app/cta-dark`          | `#32C875` (`keyboard.app/accent-dark`)  | `Keyboard.appCtaDark`         | the catalog's CTA in dark: the one accent button                                              |
| `app/cta-light`         | `#01762F` (`keyboard.app/accent-light`) | `Keyboard.appCtaLight`        | the catalog's CTA in light: the one accent button                                             |
| `app/cta-text-dark`     | `#1D1B16` (`brand.ink`)                 | `Keyboard.appCtaTextDark`     | the catalog's CTAText in dark: ink on green, as the site                                      |
| `app/cta-text-light`    | `#FFFFFF` (`brand.white`)               | `Keyboard.appCtaTextLight`    | the catalog's CTAText in light                                                                |
| `app/muted-dark`        | `#A5A4A2` (`brand.neutral/500`)         | `Keyboard.appMutedDark`       | the catalog's Muted in dark                                                                   |
| `app/muted-light`       | `#4A4945` (`brand.neutral/900`)         | `Keyboard.appMutedLight`      | secondary text on grouped backgrounds and rows in light mode                                  |
| `app/page-dark`         | `#1D1B16` (`brand.ink`)                 | `Keyboard.appPageDark`        | the catalog's Page in dark: ink, the website's ground                                         |
| `app/page-light`        | `#FDFCF8` (`brand.paper/page`)          | `Keyboard.appPageLight`       | the catalog's Page in light: the design system's page                                         |
| `app/text-dark`         | `#F5F3EB` (`brand.paper/tint`)          | `Keyboard.appTextDark`        | the catalog's Text in dark                                                                    |
| `app/text-light`        | `#1D1B16` (`brand.ink`)                 | `Keyboard.appTextLight`       | the catalog's Text in light                                                                   |

<!-- tokens:end keyboard -->

<!-- tokens:begin gradients -->

<!-- tokens:end gradients -->

## Metrics and motion

Every size, gap, radius, opacity and duration the app's screens and the
keyboard's own parts use. The keys' numbers among them — Apple's, measured
(Apple's geometry, above) — go to KeyboardKit's layout configuration
(`KeyboardLayoutConfiguration.blurt`), and the parity run checks what
KeyboardKit draws from them against Apple's keyboard. Every row here is read
by a view: the rows the hand-drawn keyboard alone read went with it.

<!-- tokens:begin metrics -->

| Token                    | Points   | Swift                          | Use                                                                                                                                      |
| ------------------------ | -------- | ------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------- |
| `addterm/chip-gap`       | `6`      | `Metrics.addtermChipGap`       | between the chip's glyph and the word                                                                                                    |
| `addterm/chip-max-width` | `200`    | `Metrics.addtermChipMaxWidth`  | the widest the chip grows in the bar, so the status line keeps its room; a longer word truncates                                         |
| `addterm/chip-pad`       | `10`     | `Metrics.addtermChipPad`       | the selected-word chip's side padding                                                                                                    |
| `addterm/inset`          | `6`      | `Metrics.addtermInset`         | the bar's side padding: the status line from the leading edge, the + from the trailing one                                               |
| `app/form-inset`         | `12`     | `Metrics.appFormInset`         | first section below inline navigation bars                                                                                               |
| `app/hero-gap`           | `14`     | `Metrics.appHeroGap`           | between the hero's pieces                                                                                                                |
| `app/line-gap`           | `6`      | `Metrics.appLineGap`           | between lines of one thought                                                                                                             |
| `app/page-pad`           | `20`     | `Metrics.appPagePad`           | the screens' side padding                                                                                                                |
| `app/row-pad-y`          | `8`      | `Metrics.appRowPadY`           | a list row's top and bottom inside a card                                                                                                |
| `app/section-gap`        | `24`     | `Metrics.appSectionGap`        | between the home screen's sections                                                                                                       |
| `app/stack-gap`          | `12`     | `Metrics.appStackGap`          | between a section's eyebrow and its content, and between cards                                                                           |
| `app/stat-gap`           | `16`     | `Metrics.appStatGap`           | between the stats in the card, and between its rows                                                                                      |
| `card/border`            | `1`      | `Metrics.cardBorder`           | the card's hairline                                                                                                                      |
| `caret/height`           | `20`     | `Metrics.caretHeight`          | —                                                                                                                                        |
| `caret/lead`             | `1`      | `Metrics.caretLead`            | the caret's gap from the text                                                                                                            |
| `caret/radius`           | `1`      | `Metrics.caretRadius`          | —                                                                                                                                        |
| `caret/width`            | `2`      | `Metrics.caretWidth`           | —                                                                                                                                        |
| `glyph/hit`              | `44`     | `Metrics.glyphHit`             | the +, × and ✓ touch targets: the HIG's 44 pt square around a size/glyph symbol                                                          |
| `key/gap`                | `6`      | `Metrics.keyGap`               | between caps, the iPhone's: half each side is KeyboardKit's cell inset                                                                   |
| `key/height`             | `43`     | `Metrics.keyHeight`            | every cap: the iPhone's, measured (apple-geometry-glass-402.json); with row/gap it is KeyboardKit's row height                           |
| `key/min-width`          | `43.333` | `Metrics.keyMinWidth`          | the probe field's height in the app: the iPhone's 123 key at 402 pt                                                                      |
| `key/modifier-opacity`   | `0.14`   | `Metrics.keyModifierOpacity`   | contrast between modifier and character keys                                                                                             |
| `key/radius`             | `8`      | `Metrics.keyRadius`            | every cap's corner: the iPhone's (fitted 8.17), set on KeyboardKit's button style                                                        |
| `margin/bottom-keys`     | `13`     | `Metrics.marginBottomKeys`     | under the bottom row of caps: the iPhone's; less half a row gap is KeyboardKit's bottom edge inset                                       |
| `margin/side`            | `6.5`    | `Metrics.marginSide`           | at the keyboard's sides: the iPhone's cap margin, (402 − 10 letters − 9 gaps) / 2; less half a key gap is KeyboardKit's edge inset       |
| `margin/vertical`        | `8.667`  | `Metrics.marginVertical`       | between the bar and the first row of caps: with voicebar/height it is the iPhone's 52.667 pt band above the keys                         |
| `opacity/disabled`       | `0.45`   | `Metrics.opacityDisabled`      | unavailable keyboard actions                                                                                                             |
| `opacity/hit-area`       | `0.015`  | `Metrics.opacityHitArea`       | keep taps in the menu button’s padding inside the keyboard extension                                                                     |
| `opacity/legend-muted`   | `0.5`    | `Metrics.opacityLegendMuted`   | the + at rest                                                                                                                            |
| `opacity/placeholder`    | `0.72`   | `Metrics.opacityPlaceholder`   | the field's placeholder                                                                                                                  |
| `opacity/press-brighten` | `0.15`   | `Metrics.opacityPressBrighten` | a key lightens this much while pressed                                                                                                   |
| `row/gap`                | `11`     | `Metrics.rowGap`               | between rows, the iPhone's: half above and half below is KeyboardKit's cell inset                                                        |
| `style/chip-gap`         | `4`      | `Metrics.styleChipGap`         | between the style's name and the chip's chevron                                                                                          |
| `style/chip-height`      | `30`     | `Metrics.styleChipHeight`      | the style chip and each style in its row: a pill lighter than a key, centred in the bar                                                  |
| `style/chip-pad`         | `12`     | `Metrics.styleChipPad`         | the style chip's and a style option's side padding                                                                                       |
| `style/row-gap`          | `6`      | `Metrics.styleRowGap`          | between the styles in their row                                                                                                          |
| `term/border`            | `1`      | `Metrics.termBorder`           | the field's hairline                                                                                                                     |
| `term/gap`               | `8`      | `Metrics.termGap`              | × · field · ✓                                                                                                                            |
| `term/height`            | `36`     | `Metrics.termHeight`           | the key-term field's capsule                                                                                                             |
| `term/inset`             | `2`      | `Metrics.termInset`            | the field row's side inset                                                                                                               |
| `term/pad`               | `14`     | `Metrics.termPad`              | the field's side padding                                                                                                                 |
| `term/radius`            | `8`      | `Metrics.termRadius`           | the key-term field: the brand's input corners (radius/input)                                                                             |
| `voicebar/button-width`  | `112`    | `Metrics.voicebarButtonWidth`  | Start and Stop share one target at the trailing edge of the toolbar                                                                      |
| `voicebar/height`        | `44`     | `Metrics.voicebarHeight`       | the bar above the keys (KeyboardKit's toolbar), in the slot Apple's suggestion bar takes: the menu, status, Start and the key-term field |
| `waveform/height`        | `86`     | `Metrics.waveformHeight`       | reserved height while dictating, independent of microphone level                                                                         |
| `waveform/width`         | `126`    | `Metrics.waveformWidth`        | width of the nine-bar Blurt waveform at full size                                                                                        |
| `wordmark/height`        | `22`     | `Metrics.wordmarkHeight`       | —                                                                                                                                        |

<!-- tokens:end metrics -->

The system handles transitions. Reduce Motion keeps the caret steady and the countdown still.

<!-- tokens:begin motion -->

| Token        | Value  | Swift              | Use                                                                                                      |
| ------------ | ------ | ------------------ | -------------------------------------------------------------------------------------------------------- |
| `caret`      | `0.5`  | `Motion.caret`     | the caret's blink                                                                                        |
| `chip-hold`  | `0.6`  | `Motion.chipHold`  | holding the chip opens the field instead of adding; longer than a firm tap                               |
| `space-hold` | `0.15` | `Motion.spaceHold` | the space bar's hold before it moves the cursor; a tap on space is under this, so it still types a space |

<!-- tokens:end motion -->

## The app's screens (`BlurtiOS/Sources/`)

**Setup** starts with AssemblyAI sign-in or a secure API key sheet. The key is verified
before saving. With a key, the user can grant microphone access, follow the keyboard instructions
or continue and finish later in Settings. The privacy sheet names AssemblyAI, lists the data
sent and links its policy before asking for consent. Dismissing it declines. Setup also shows
the session switch and return instructions if a keyboard session starts before setup finishes.

**Navigation** uses a system tab bar for Dictation, Library and Words, each with its own navigation stack.
A toolbar button opens Settings from every tab. A keyboard hop selects Dictation and an incoming
term pack selects Words. The app keeps the consent and import sheets at the root.

**Dictation** leads with the session switch, permission recovery and an explanation of what the
microphone does between dictations. All Time appears after the first dictation and measures
time saved against the phone average of 36 words per minute. Show hours and whole minutes,
using `<1 min` for positive estimates below a minute.
Recent shows the three newest saved dictations with a one-tap copy action.
Both lists use a single-line preview, with two lines for search and accessibility sizes. Tap a preview for the full selectable dictation.
Copy always includes the entire dictation. Its VoiceOver label identifies the row by date and time.
Search previews show the match when it falls after the opening words.
Library groups saved text by day and supports search, copy, sharing and deletion. It uses
the Mac app’s TranscriptStore in the phone app’s own container. It never restores saved
text to the session’s context ring. Deleting an entry also removes its spoken text from the
history used for future requests. A secure field never contributes an entry.

**Words** uses a grouped list with Edit and swipe deletion. The add sheet accepts
comma-separated terms up to the provider limit. Share exports only the saved terms, excluding the supplemental contact list. The shortcut editor
supports creation and editing, rejects duplicate phrases and keeps expansions local.
The editors preserve long pastes and explain limits before saving. Only a changed draft needs
confirmation to discard. Shared lists show which terms are selected and let you toggle them together.

**Settings** groups setup, hands-free dictation, session duration, audio route, transcription,
account, data and app information. Session Timeout defaults to 5 minutes of inactivity. A saved
timeout takes precedence. The microphone disclosure follows the active idle mode.
Resetting statistics and deleting a custom style require
confirmation anchored to the initiating row. Writing Style opens the list of styles, presets and editors.
Replacing a draft with a preset requires confirmation. The editor preserves over-limit text
until corrected and reports the UTF-8 byte count. Saving a new style activates it.

**App switcher** shows a static, opaque reminder to keep Blurt open while a listening window
is active. The duration comes from the same setting as the session timer.

## Feedback and accessibility

Haptics (`KeyboardModel.haptics`): medium impact on `recording`, light on the
stop, `.success` on pasted/copied, `.error` on error — with one line of words
at most, they are half of the feedback. The click on the mic's press is
KeyboardKit's, as on every key. The DX7 start/stop cues play in the app, not
the keyboard. The mic key is a button labelled Start dictation / Finish dictation /
Open Blurt (`VoiceState.accessibilityLabel`). Its value reports dictation progress
or the error message. The Open Blurt button takes the place of Start when the keyboard needs the app.
A full dictionary replaces the selection action with an announcement and a visible explanation. VoiceOver
offers an action to edit a selected term before adding it. Under Reduce Motion
the caret holds steady and
the waveform still follows the level.

## The two processes, and every number

The app listens and transcribes; the keyboard is a remote control. They talk
over the App Group's `UserDefaults` (payloads as JSON) plus Darwin
notifications that carry nothing and just say "look" (`BlurtiOSCore/BlurtShared.swift`).

| Rule                    | Value                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  | Why                                                                                                                                                                                                      |
| ----------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| presence                | `SharedStore.appHeartbeatInterval` 5 s (the app, while its window is open), `SharedStore.keyboardHeartbeatInterval` 4 s (the keyboard, while on screen); `SharedStore.presenceWindow` 15 s                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             | more than twice a heartbeat, so one missed beat isn't absence; a killed process is absent within seconds                                                                                                 |
| keyboard presence       | one `KeyboardPresenceRecord` under `Key.keyboardPresence` — `processID` (`KeyboardProcess.id`, drawn once per keyboard process), `controllerID` (one per host field), `pid`, `seenAt`, `onScreen` — written on every appearance and every keyboard beat, `onScreen: false` on leaving, and signalled with `Signal.keyboard`; written over its own process's record only, as read the moment before (`SharedStore.writeKeyboardPresence(_:ifOwnedBy:)`; UserDefaults has no compare-and-write), and only while the record is its own controller's                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       | a keyboard leaving in one host must not erase the one that just came up in another, nor the next field's in its own process; the watchdog and the relay read one record (`SharedStore.keyboardOnScreen`) |
| leaving with a stop out | `KeyboardModel.leaveGrace` 1.2 s (`BlurtShared.stopDeadline`): a keyboard leaving the screen with its own release or cancel still out keeps its record on screen until the app's ack settles the stop, or that long, whichever first; with nothing out, presence ends at once                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          | the release command and the `keyboard` signal race: a record already off screen has the owner watchdog release the dictation the command is ending — a second release, logged as a dead keyboard         |
| readiness record        | `listeningState` + the `state` signal: `launchID`, `sequence`, `window`, `idle`, `micLive`, `reason` (`ListeningState`)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                | no stale "ready" after a relaunch or a close; the keyboard decides between a press and a hop from this and nothing else                                                                                  |
| readiness lease         | `ListeningState.lease` 15 s, renewed every `SharedStore.appHeartbeatInterval` (5 s); never `distantFuture`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             | a killed or suspended app reads as absent within 15 s                                                                                                                                                    |
| listening               | `isReady`: window `open` **and** `micLive` **and** the lease not lapsed                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                | a killed app, a phone call or a dead mic, with the window's end still in the future                                                                                                                      |
| window lifetime         | `SharedStore.windowMinutes` after the last word (`utteranceEnded`); floor `RecordingLimits.maxAudioSeconds` 1200 s from a recording's start; `ListeningWindowMachine.untilStopped` 0 = until stopped                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   | "Ends after N idle minutes" is literally true, and a short window can't end a long dictation partway                                                                                                     |
| interruption → resume   | a call, Siri or another app's recording ends the utterance (words kept) and pauses the window; resume on `.ended` by polling `source.isOpen` every `ListeningWindow.resumePollStep` 50 ms for `ListeningWindow.resumePoll` 500 ms, never a start from the background, and from the background only while the idle mode is live (a source parked under a dead keeper waits as `needsForeground`); after the poll times out, the heartbeat can recognize a late return of a live source and idle mode; the next foreground can start capture again                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       | the window is never closed over a pause; iOS refuses a recording started from the background                                                                                                             |
| background task         | `BlurtShared.releaseBackgroundTask` 25 s, around an interruption (`ListeningWindow.interruptionTask`, `blurt.interruption`) and from a release to the dictation's terminal phase (`DictationCoordinator.releaseTask`, `blurt.release`)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 | the words of a dictation cut short still land after the host put Blurt in the background                                                                                                                 |
| owner watchdog          | `BlurtShared.ownerWatchdog` 10 s: the owner keyboard's presence not on screen or older than that while a dictation is in flight → one release, words kept; asked every keyboard beat and on the `keyboard` signal; another keyboard's record off screen counts only once it is that old, since it may have landed over the owner's beat                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                | a dead keyboard never leaves the mic on for the `RecordingLimits.autoReleaseSeconds` 1195 s cap                                                                                                          |
| press ack               | `BlurtShared.pressDeadline` 1.2 s: a press with no `CommandAck` (`Key.ack`, `Signal.ack`) and no phase naming it (`PhaseSnapshot.answers`) by then is unanswered (`PressHandshake`): the gate resets, the line says "Tap to open Blurt", and the next tap hops with `unanswered`; the app answers `started`, `busy` (a dictation already in flight: the tap latches onto it) or `notListening` with the record's reason, and the ack is stamped with the app's `launchID`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              | a press is a promise the app has to answer: a gate latched over a press nobody read would hold the next tap                                                                                              |
| mic hold                | `PressHandshake.defaultHoldThreshold` 350 ms: a finger down at least this long is a hold, and its lift sends the release at once; a shorter one is a tap, which starts and leaves the dictation running for the next tap, whose finger down sends the release                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          | tap to talk, or hold to talk; nothing waits for the finger                                                                                                                                               |
| stop ack                | `BlurtShared.stopDeadline` 1.2 s: a release or cancel with no ack by then is let go on the keyboard — the gate settles, and the app's watchdog ends the dictation if its keyboard is gone; a terminal phase for the dictation ends the stop sooner                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     | a stop whose answer was lost must not hold the gate over a dictation already over                                                                                                                        |
| command retry           | one resend of the same command — same id, stamp and text — at `KeyboardModel.commandRetryDelay` 600 ms (`PressHandshake.defaultRetryDelay`) with no answer, for a press and for a stop alike; the app answers a resend with the command's original outcome (`CommandRouter`)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           | a missed Darwin notification would leave the gate latched over nothing; the second copy never starts a second dictation                                                                                  |
| hop URLs                | `blurt://start?reason=<FailureReason>` opens a window (`BlurtShared.startURL`, read back by `BlurtShared.hopReason`): `sessionOff`, `needsForeground`, `opening`, `interrupted`, `micBusy`, `micSilent`, `mediaReset`, `noKey`, `noConsent`, `micDenied` and `network` from the app's record or ack, `unanswered` and `suspended` derived by the keyboard; `blurt://setup?need=fullAccess` (`BlurtShared.setupURL`, `BlurtShared.fullAccessNeed`) shows the setup step and opens none                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  | the keyboard says why it hopped; a keyboard without Full Access can't dictate whatever the app does                                                                                                      |
| hop return              | the keyboard resolves the host on appearance (`HostApp.bundleID`, then `KeyboardKitHostPlugin` with Full Access, cancelled on disappearance). `BlurtShared.startURL(reason:host:)` carries it. `SharedStore.takeKeyboardHop` requires the same URL from the App Group, once within 10 s, before trusting `BlurtShared.hopHost`. The app brings the host back (`HostReturn.open`, private) once the window can stay live (`HopReturn.isReady`), immediately under a held mic, on the keeper’s report under Picture in Picture (`idle: pip`), or at `BlurtShared.hopReturnCap` 1.5 s after open. Closing or leaving cancels the return. Refusal offers a named button with a fixed app link where available. Messages uses the bundle id because `sms:` opens a new draft. Unknown hosts keep the iOS back-link hint.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    | a session turned on from the keyboard costs one flash of Blurt and no swipe; the mic never leaves the front before it may                                                                                |
| audio session           | `.playAndRecord` / `.default` / `[.defaultToSpeaker, .allowBluetoothA2DP]` (`SystemAudioSession.baseOptions`), `.allowBluetoothHFP` only with "Use AirPods mic" (`SharedStore.airPodsMic`, off by default); `setAllowHapticsAndSystemSoundsDuringRecording(true)` before `setActive`; `setPreferredInput(builtInMic)` after activation and on every route change unless the opt-in; `setActive(false)` skipped while interrupted; never `.mixWithOthers`, never a keep-alive sound                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     | Typeless's own session, read off a phone log (2026-11-04); music on AirPods stays stereo for the window; deactivating during a call throws                                                               |
| idle keeper             | `-BlurtIdleMode pip` (Debug only, held microphone is the session default): one frame of `PictureInPictureKeeper.frameWidth` 4683 × `frameHeight` 1, a layer `sourceSize` 369 × 0.079 pt, which iOS frames at 112 × 0 pt; the mic opens per dictation                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   | Typeless's shape, read off a phone log (2026-11-04): a Picture in Picture scene gives the process the foreground role a recording's start needs                                                          |
| result freshness        | `KeyboardModel.resultFreshnessWindow` 10 s                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             | a notification held for a suspended keyboard arrives minutes late                                                                                                                                        |
| result addressing       | `ResultAddress` = the field that sent the accepted stop, else the one whose press started the dictation: its keyboard process (`recipient`), `controllerID` and `documentID` (`UITextDocumentProxy.documentIdentifier`); a keyboard inserts only into the field named (`DictationResult.isFor`), and one over another field leaves the words for the clipboard                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         | two live keyboards (two host apps) must not both insert, and words must not follow the user into a field they tapped while waiting (#346)                                                                |
| result delivery         | the app waits `KeyboardRelayInjector.deliveryTimeout` 3 s (every `KeyboardRelayInjector.deliveryPoll` 250 ms) for the keyboard to take the result; else clipboard + "Copied"                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           | "Pasted" is never a guess                                                                                                                                                                                |
| result re-signal        | once, at `KeyboardRelayInjector.resignalAfter` 1 s, if the result is still there                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       | a missed Darwin notification costs a second one, not the words                                                                                                                                           |
| command freshness       | `BlurtShared.commandFreshnessWindow` 10 s                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              | a held press from minutes ago must not start a dictation on resume                                                                                                                                       |
| phase staleness         | notices `PhaseSnapshot.noticeStaleAfter` 3 s (the longest dwell + 1); in flight `PhaseSnapshot.inFlightStaleAfter` 1210 s (`RecordingLimits.maxAudioSeconds` 1200 s + 10)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              | the keyboard reads the snapshot on every appearance                                                                                                                                                      |
| notice dwell            | `PhaseSnapshot.pastedDwell` 1.2 s; `PhaseSnapshot.noticeDwell` 2 s for copied and error                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                | the Mac's 0.8 / 1.6 s, a little longer with no hover                                                                                                                                                     |
| status line             | `VoiceNotice.line` (`KeyboardModel.statusLine`): one line under the mic, or none. Precedence: no Full Access — "Allow Full Access in Settings" (a tap opens the setup); then the phase's own notice — an error's reason, "Copied to the clipboard", "Still transcribing…" after `VoiceNotice.transcribingPatience` 3 s of processing (a tap buzzes), the countdown "30 s left" … "1 s left" through the last `VoiceNotice.countdownWindow` 30 s before `RecordingLimits.autoReleaseSeconds`; then the readiness line, one per `FailureReason` (`FailureReason.line`): "Tap to open Blurt" (`sessionOff`, `unanswered`, `suspended`), "Open Blurt to start" (`needsForeground`, `opening`), "Mic paused — tap to reconnect", "Mic unavailable — tap to reconnect", "The mic went silent — tap to open Blurt", "Audio was reset — tap to open Blurt", "Add your API key in Blurt", "Open Blurt to continue", "Allow the microphone in Settings", "No connection — tap to try again" (the one that presses again rather than hopping); nil while the handshake has a press, a dictation or a stop in hand, and while ready and idle. For 2.5 s after a key term is refused at the cap, "Dictionary full. Remove a term in Words." stands in for whichever line would show, its tap unchanged. The strings live in `VoiceNotice.Copy`; a tap on the line does what it says, through `KeyboardModel.tapMic` | the words and the tap never disagree; ready and idle is wordless, as Apple's keyboard is                                                                                                                 |
| held error              | `KeyboardModel.heldError`: the last `.error` phase, kept for the line after `PhaseSnapshot.noticeDwell` 2 s settles the picture back to idle; cleared by the next finger down on the mic, never by time                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                | the words say why until the user acts; the picture settles as the Mac's pill does                                                                                                                        |
| tap travel              | `KeyboardInteraction.tapTravel` 12 pt: the chip (the +) acts on release only if the finger travelled less; the keys' touches are KeyboardKit's                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         | a swipe that started on the chip adds nothing                                                                                                                                                            |
| level publish           | every 80 ms while recording — a literal in `DictationCoordinator.observeLevels`, the app side's to name (see the app side's rows below)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                | the element's meter, off the capture path's back                                                                                                                                                         |
| silence watchdog        | `UtteranceFeed.silenceSeconds` 1 s of digital silence (every sample zero) in an open utterance → the source says `silent` → the window pauses with `micSilent`; held off for every start and again on a route change until the first chunk with sound, at most `UtteranceFeed.startGraceSeconds` 3 s                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   | no live route delivers a second of exact zeros; a route coming up, held or parked, delivers them; a dead mic is said, not recorded                                                                       |
| home error              | `HomeStatus.errorDwell` 3 s, cleared sooner by any change of the window's state                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        | a headline about a failure never outlives the session it happened in                                                                                                                                     |
| lexicon refresh         | `KeyboardModel.lexiconRefreshInterval` 3600 s (hourly)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 | thousands of contacts on a keyboard memory budget                                                                                                                                                        |
| the bar                 | `voicebar/height` 44 pt above the keys and `margin/vertical` 8.667 pt to the first row                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 | The menu and Start share a row at rest.                                                                                                                                                                  |
| the mic's place         | `KeyboardLayout.blurt(for:)` leaves Space intact. Start is `voicebar/button-width` 112 pt wide at the right of the toolbar.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            | The keyboard opens on numbers and punctuation.                                                                                                                                                           |
| the visual numbers      | see Metrics and motion above                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           | generated from `Design/tokens.json`; the views carry no literals                                                                                                                                         |
| term packs              | ≤ `TermPack.fileCap` 64 KB, ≤ `KeyTerms.termCap` 100 terms, ≤ `TermPack.lengthCap` 80 characters each                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  | the request's cap; unbounded input from a stranger                                                                                                                                                       |
| log subsystem           | `BlurtShared.logSubsystem` `com.assemblyai.blurt.iphone`: the app's `HostIdentity.subsystem`, and the keyboard's `KeyboardLog` (`Keyboard`) and `Container` loggers                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    | one predicate reads both processes; the engine's `HostIdentity` is never configured in the keyboard's process, so a logger of its own would write under the Mac app's name                               |

<!-- app-side:begin — the app side's review adds its rows here; every number a named constant -->

**The app side's rows** land here from its review. Until they do, one number
in the table is still a literal in the app: the level publish's 80 ms
(`DictationCoordinator.observeLevels`).

<!-- app-side:end -->

Tests pin the rules that can be pinned (`BlurtiOSTests`: the contract, the
gate, results, the term field, the feed, the layout with the mic, Apple's
geometry, the interaction rules, the voice state, the home's words, the
tokens); anything that gains a number here should gain a line there.
`SessionContractNumbersTests` reads every number in this table off its named
constant, asserts the value the row documents, and greps this section for the
constant's name beside the value the code holds — so a constant that moves
fails until its row says the new number, and a row reworded away from its
constant fails the same way.

## Keyboard scope

Blurt uses KeyboardKit’s free core and UIKit for English spelling and completions.
It does not provide a separate emoji keyboard or additional typing languages.
