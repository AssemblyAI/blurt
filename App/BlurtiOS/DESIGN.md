# Blurt for iPhone and iPad — design

The iOS app uses system navigation, controls, type styles and semantic colours.
The green accent, waveform and wordmark identify Blurt. The keyboard uses KeyboardKit’s
free core to keep familiar typing behaviour, including shift, delete, symbol pages,
cursor drag and input clicks. Blurt opens on letters with a menu and mic above the keys.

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
    # the keyboard used, with the app listening: the mic beside the menu, letters on arrival,
    # letters typing, the menu links, a dictation started and stopped,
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
dictation key and the active style's checkmark — and the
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

The measurements describe an iPhone in portrait. In landscape, the typing
pages use KeyboardKit’s shorter rows so the host has room for search results.
The dedicated digit pad keeps its taller rows for the letters under each digit
and omits the toolbar.

On iPad, `KeyboardLayout.blurt(for:field:)` keeps KeyboardKit’s standard geometry
for the current orientation and routes emoji keys to Blurt’s palette. This also covers the floating keyboard, which uses
phone-shaped rows. The iPhone measurements apply only when the device itself
is a phone. The menu and listening view use the same row heights and edge
insets as the keys they replace. The mic stays in the toolbar on both devices.

## The mic's place

The iOS 26 glass container supplies 10 pt of the bottom margin on the iPhone 17
simulator. Subtracting that inset places the first and last caps at the same
height as the system’s. The classic layout keeps the whole margin. The button
style applies the measured radius because the default style overrides the layout.

The mic is the only dictation button. It sits on the right of a 44 pt toolbar with
the keyboard menu on the left. The extension sets `hasDictationKey` to tell iOS
to suppress its own dictation key. The bottom row keeps the standard space bar.
Blurt also reserves `margin/vertical` above the toolbar and its overlays.
On iOS 26.5, a field with an input accessory can lose the system's 17 pt top
margin even when the accessory has zero height. The extension sees the same
safe area either way. Its own margin keeps the controls clear of the edge
without changing the keys or the distance from the mic to the first row.
Ordinary fields open on letters. The 123 key opens numbers and the
symbol key opens additional punctuation. The field’s input and Return traits
can change without dismissing the keyboard. `KeyboardField` follows those
changes and resets the page and overlays on a new field. Typing in the same
field preserves the user’s page. Email, URL, web search and social rows keep
their punctuation beside the space or page keys. Numbers and punctuation
opens on 123. Dedicated number and decimal pads omit the toolbar, with the
regional decimal separator only on a decimal pad. There is no placement preference.

## Keys

KeyboardKit's, as Apple draws them: the caps, their colour and corner, the
press, the callouts, shift and caps lock, 123 / #+= /
ABC turning the pages, the space bar's hold moving the cursor
(`spacebarLongPressBehavior` = `.moveInputCursor`, after `motion/space-hold`
0.15 s rather than KeyboardKit's half second — just past a tap, so a tap
still types a space) and the input clicks.
The case is KeyboardKit's rule too — uppercase at a sentence's start in a
field that capitalizes sentences, lowercase after the first letter, shift
for one letter. `BlurtKeyboardView` observes the context and recomputes
`KeyboardLayout.blurt` on every change. SwiftUI reuses `KeyRows` when the
layout, services and color scheme are unchanged. A case or page change still
updates the keys. The flows' case check uses `-BlurtProbeSentences` to catch
stale uppercase keys. Space commits on release. The handler skips a final
unhandled Space event only when there is no cursor drag to finish.
The KeyboardKit emoji switcher and spelling service stay off. Blurt uses the
emoji slot beside 123 to open a horizontally scrolling set of common emoji.
The category controls, ABC and Delete stay below the grid. Opening the keyboard
menu preserves the selected category. Returning to letters or changing fields
resets it. No recents are saved.

Backspace deletes on contact. A hold repeats after 500 ms, then every 100 ms
for 20 more characters. At 2.5 seconds it starts removing two words every
350 ms. Each word includes one leading space. `KeyboardBackspaceProbe`
records the host field’s edit times and remaining lengths for the same
presses on both keyboards. These timings come from the iOS 26.4 simulator.
The numeric pad and emoji palette use the same repeat handling.
The keyboard refreshes suggestions after the hold so intermediate spellings
don’t slow down deletion. Space leaves a word shortened by Backspace alone.

One bundled model supplies English completions, next words and corrections on device.
It sees up to 192 preceding characters, of which it reads the last 16 word pieces, and
the letters typed of the word in progress. After a space the keyboard offers
next words. These always require a tap, and a word is shown only when the model gives it
at least an even chance. The toolbar shows
the quoted word on the left, the best match in the middle and another option
on the right when available. Tap the quoted word to keep it. Tap a completion
to insert it, or press Space to accept the highlighted correction.
Backspace removes the separator and keeps the correction. Tap the original
spelling beside the undo arrow to restore it. Apple shows that choice at the
cursor. A keyboard extension can show it in the suggestion bar.
At the end of the field
a tap adds a space. After a tap, the keys follow the field’s capitalization again unless
Caps Lock is on. Punctuation replaces that space if it comes next. Spaces
typed by hand stay put. The active document, selection
and cursor context must still match before a suggestion can replace text.
Password fields, identifiers and fields with correction disabled
are excluded. With Full Access, saved key terms are protected. A matching
single-word key term takes the middle slot with its saved capitalization.
The phone’s supplementary lexicon protects names and offers name completions
from three letters. A text replacement needs an exact shortcut and a tap.

The English Transformer has four layers, 256 wide, with causal attention over 16 word
pieces from a vocabulary of 8,192. A second input carries up to 16 typed letters, so a
slip still points at the intended word. A beam search (5 beams, 4 pieces deep) spells
out whole words.

Space corrects a word by these rules, in order. `KeyboardSuggestions.Rule` holds the numbers,
and `piece_bench.py` is the same rule in Python for the public benchmarks.

| Case                         | Rule                                                                                                            |
| ---------------------------- | --------------------------------------------------------------------------------------------------------------- |
| Protected                    | Key terms, lexicon names, a capital mid-sentence and one-letter words are never changed                         |
| Contraction without its mark | A fixed list (`dont`, `im`, `thats`…) always gets its apostrophe                                                |
| Missed Space                 | The split must average −5 a word on the model’s score without letters, and beat a real word typed whole by 4.5  |
| Apostrophe only              | The marked form may trail the typed one by 2                                                                    |
| A real word                  | Another word within the edit limit must lead by 7                                                               |
| Not a real word              | Another word within the edit limit must lead by 1; the four commonest real words one edit away join the choices |

Scores are natural-log probabilities. A real word is one in `lexicon.txt`: the 16,384
words of `words.txt` and every word seen at least 20 times in the web training text,
103,227 in all. The edit limit is two, or one for a word of four letters or fewer,
counting a swap of neighbours as one. A name can recur from the
same 192-character window. No text is saved or uploaded for predictions.
Blurt reuses the model’s scores while the word and its preceding context are
in the same field. It discards the scores when the context changes or suggestions
clear. The model can rank UIKit’s spelling candidates outside the three visible
predictions. UIKit, the local word counts and the next-word scores propose
candidate spellings. A second four-layer Transformer decides whether to
accept a spelling change. When it rejects the leading candidate for a
misspelling, it also scores the checker's other guesses and words the
predictor expects within two edits, and it holds those to a higher score. It sees up to four words to the left, the typed
and proposed spellings, and any following word already typed. It shares
the predictor's vocabulary and word vectors and keeps no typing history.
The keyboard makes its decision before Space. The user can still tap a
suggestion when automatic replacement would be too risky.

The model requires more evidence to change a recognized word than a flagged
misspelling. For an adjacent-key alternative such as “out if”, it can wait for
“town” before proposing “out of town”. Changing a phrase requires a matching
preceding Space commit, including the document and surrounding text. The
keyboard protects saved spellings, shortcuts and names and never looks ahead
in the document to infer a future word.

The keyboard can split one misspelling into up to three words. It can
also reconsider a boundary after the next word arrives. For example, after typing “seey ou”,
even if the first Space already changed “seey” to “seen”, the second Space
can commit “see you”. The left slot shows the entire span that will change.
After Backspace, tapping “seen ou” restores the text visible before the second Space.
When the first word of a field could be a contraction, the next word can
also supply evidence for inserting an apostrophe, as in “lets go”.

This is limited to the previous Space commit in the same document. A change
to the surrounding text, a selection, a suggestion tap, an undo or leaving the
field invalidates the pending correction. The keyboard checks the document
and text again just before replacing anything. It never looks behind a saved
term or a shortcut to find more words to edit. The [phrase benchmark](../../evals/keyboard-usage/README.md#multiword-autocorrection)
compares the text after each Space with Apple’s keyboard in the same simulator.

Space can finish a fragment only at the end of the field, when UIKit flags
a spelling error and the leading completion has strong support. It needs
at least four letters in context or six in isolation, and two to five more
letters to finish the word. An unambiguous continuation or several related
forms are evidence for finishing it. Punctuation alone never extends a fragment.
For example, “See you tomorr” can become “See you tomorrow” while “send a mess”
stays literal. When two suggestions are variants of one word, the right slot
can show a different continuation. The same rules apply to all stems.

`KeyboardPredictionProbe` captures the bar after each key for Apple and Blurt
in the same English fields, and logs the committed text after Space. Its
emoji test checks insertion, deletion, category changes and a return to letters.
The field tests use `-BlurtProbeTraits` to switch within one form, including
phone and password fields where iOS supplies the keyboard.

`KeyboardSpaceProbe` in the `BlurtiOSProbe` scheme compares the text committed
on Space. Run it on a simulator with US English and Blurt both enabled.
Each case opens a fresh field, prefills the context, taps the final word or
fragment, checks the input and takes a screenshot before pressing Space.
The log records `SPACE|input|Apple|Blurt|` including trailing spaces. The
probe reports differences because the system dictionary can learn words.
If a letter tap leaves the field unchanged, the probe waits, logs the miss
and retries that letter once. Wrong input, a missing keyboard or a missing
space fails the test. It never retries a scored answer.

The paired checks cover 20 everyday phrases, 23 short fragments and all 50
spelling inputs and 20 partial words from Feanor Labs’ [Auri iPhone Keyboard Benchmark 2026](https://github.com/Feanor-Labs/auri-keyboard-benchmark-2026/blob/27dd9106ae6837f60229b2b5f94cc81ae7f536ca/language-corpus.json)
([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)). The original JSON is
a resource of the UI test bundle only.

Run `KeyboardSpaceProbe/testLanguageBenchmark` to score Blurt against the
published targets. Each `CASE` line records the case ID, typed input, expected
answer, committed text, visible choices and result. The `LANGUAGE` line
weights correct Space commits out of 40, top-three completions before Space
out of 20, and top-three next words after Space out of 15. A keyboard can
match the local Apple keyboard and still miss a published target. Record
the device, iOS version and dictionary state when comparing results.

The English contraction probe (`KeyboardContractionProbe/testCompare`) taps the
same keys on Apple’s keyboard and Blurt’s in fresh fields, then compares the
complete text including apostrophes, spaces and punctuation. UIKit can suggest
a missing apostrophe even when the letters form a valid word. Blurt asks the
checker to complete the part before that apostrophe in the original context.
It compares the two spellings in UIKit’s ranked results and keeps the literal
word on a close call below the first suggestion. The field can request straight
apostrophes. These corrections use the same acceptance and undo rules as
other spelling fixes.

For names, Space turns “florences” or “Florences” into “Florence’s” before
the next word. UIKit accepts the capitalized input and ranks “Florence”
first for the lowercase input. Blurt looks for an exact possessive in the
first two lowercase guesses. For an accepted capitalized name, both the
base name and its possessive must appear there. A literal match such as
“Frances” takes priority over a possessive.
`KeyboardContractionProbe/testNamePossessive` compares the
full phrase “florences stomach” with Apple’s keyboard with sentence
capitalization on and off.

The menu and Cancel controls have at least 44 pt touch targets. KeyboardKit
draws the keys. The suggestion bar uses the system face and a softer tint of
the keyboard's legend colour in each appearance.

<!-- tokens:begin type -->

| Token               | Value      | Swift                        | Use                                              |
| ------------------- | ---------- | ---------------------------- | ------------------------------------------------ |
| `size/glyph`        | `17`       | `Typography.sizeGlyph`       | the keyboard controls                            |
| `size/style`        | `15`       | `Typography.sizeStyle`       | the keyboard status line and style names         |
| `size/style-icon`   | `13`       | `Typography.sizeStyleIcon`   | the style icon and the check on the active style |
| `size/term`         | `17`       | `Typography.sizeTerm`        | spelling suggestions                             |
| `weight/chevron`    | `semibold` | `Typography.weightChevron`   | —                                                |
| `weight/glyph`      | `medium`   | `Typography.weightGlyph`     | —                                                |
| `weight/style`      | `medium`   | `Typography.weightStyle`     | —                                                |
| `weight/style-icon` | `semibold` | `Typography.weightStyleIcon` | —                                                |

<!-- tokens:end type -->

The app uses the system’s Dynamic Type styles. At large text sizes statistics stack
and preset instructions wrap. The keyboard
keeps the measured height of its rows and bar. Check both the default size and AX XXXL.

## The mic key

The mic is gray until dictation is available. Tap the green mic to start.
During startup and transcription the mic turns gray and ignores taps.
While recording, a checkmark replaces the mic in the green circle.
Tap the checkmark to finish or × on the left to cancel. Both symbols
use the same 17 pt semibold size in a 44 pt circle. Holding either does nothing.

During startup the keys give way to Blurt’s green waveform and a status label.
A timer signals live recording. The bar count, spacing and heights use the Mac overlay’s `MeterBarRow`
envelope and live microphone level. Reduce Motion removes the idle sweep and
interpolation. Transcription stops the meter and keeps the waveform green.
Transcription hides the timer and keeps Cancel available.
After the release acknowledgement, × targets the ID of the transcription on screen.
A late cancel cannot end a new dictation.

While the meter shows live recording, the keyboard requests a screen wake lock to prevent
Auto-Lock. Standalone dictation uses its capture page. During an app session the keyboard
uses a page with no microphone or message handler, since Blurt can be in the background.
Blurt also disables its own idle timer while recording in the foreground. Finishing,
cancelling or dismissing the keyboard releases the request. An idle session lets the phone
sleep normally. A denied wake lock leaves recording available, and manual lock still works.

Both recording paths play the Mac’s cue pair. Settings → Dictation Sound
selects a voice from the same catalog, previews both sounds, and includes None.

When the app has no live session, an explicit press can start a standalone
recording in the keyboard. This requires Full Access, microphone permission,
current AI consent and the shared Keychain credential. The keyboard opens a
local WebKit page with networking disabled. The first audio frame starts the
meter and upload. Both cues play on the WebKit audio graph. Finishing disconnects the tap and
mutes input immediately. Releasing the track mid-cue disrupts iPhone playback, so the keyboard
releases it after the 240 ms cue and 80 ms of output drain, with a 600 ms release timeout.
Silent mode releases immediately. A five-second startup timeout offers a retry in place.
Cancel stops the upload. Leaving the keyboard ends standalone capture.
Only the original nonsecure document can receive the result. The app imports completed text and duration on
activation. The command protocol below applies to live app sessions.

Both paths prepare the first 100 distinct contact names when the lexicon
refreshes. A standalone press rechecks the refresh timestamp in case the
keyboard missed the notification. Each press reads the user's current
terms first, then adds contact names. A typed term that matches a name
already occupies one of the 100 slots, so the same names fit as before.
Words still shows the full contact count.

`MicKey` asks KeyboardKit for one click when the tap completes. Touch and
VoiceOver both call `KeyboardModel.tapMic`. In an app session,
`PressHandshake` tracks the press until the app answers. If a second tap
arrives before the answer, the keyboard waits for the dictation ID before
sending the release so it cannot overwrite the pending press.

The keyboard checks `PhaseSnapshot.answers` against the pending press ID.
This prevents a late notice from a previous dictation from clearing the new
press. If the app disappears, the keyboard treats an in-flight phase as idle.
It never replays an expired notice. Without Full Access, the keyboard starts
with an idle handshake. `KeyboardModelFuzzTests` checks these rules across
random event sequences.

Delete is KeyboardKit's, one character like any key, right after a
dictation too. The handler tells the model when a key edited the host's
text (`hostEdited`) so spelling suggestions follow the cursor.

## The bar above the keys

The toolbar takes the height of the system suggestion bar. A setup or error
message in the middle also opens the relevant recovery path.

While typing, three equal slots fill the space between the compact controls.
The vertical dividers disappear when Space will accept the middle word.
The highlight fills that slot and leaves the other two in place. On iOS 26
the text, dividers and highlight align with the system bar relative to the
first row of letters. The tap targets stay 44 pt tall.

After a dictation lands, a neutral Undo button appears beside the menu.
The mic stays in place. Undo removes the last insertion, including any spaces
Blurt added, and restores text it replaced. It leaves the Library alone.
The keyboard keeps one edit in memory and checks the field, selection and
cursor context again on tap. It offers no Undo in password fields or when
the host does not expose the full insertion. Typing, moving the cursor,
starting another dictation or leaving the field clears the edit.

The menu replaces the keys. Close restores the same page.
Words and Settings link to their screens in Blurt. Full Access enables Writing Style
when multiple styles are available. Manage key terms in Words.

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

## Sharing key terms

Words → Key terms → **Share key terms** puts the list in the share
sheet as a `.blurtterms` file (JSON — `name`, `from`, `terms`; a declared
document type, `com.assemblyai.blurt.terms`) with the words as the message text. A
tap on the file in Messages opens Blurt with "Add N key terms?": every term
ticked, untick any, Add merges the rest without duplicates. A
`blurt://terms?add=a,b,c&name=…&from=…` link does the same (`TermPack`,
`ImportTermsView`). Files and links over 64 KB and lists over 100 distinct
terms are refused. The name and sender are shortened to 80 characters for display.
Terms keep their full spelling. The editor previews any limit on what goes to AssemblyAI.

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

Hands-Free Dictation is off by default. When enabled in Settings → Keyboard,
opening Blurt starts a session only if setup is complete and the user hasn’t
turned the session off. During a session, a dictation starts the moment the
keyboard comes up in a text field if the app is listening and nothing is in
flight. As with a manual start, tap the checkmark to finish. When the keyboard
leaves the screen with a dictation it started, it releases a recording (the words still land, on the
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

| Token                    | Points   | Swift                          | Use                                                                                                                                |
| ------------------------ | -------- | ------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------- |
| `app/form-inset`         | `12`     | `Metrics.appFormInset`         | first section below inline navigation bars                                                                                         |
| `app/hero-gap`           | `14`     | `Metrics.appHeroGap`           | between the hero's pieces                                                                                                          |
| `app/label-icon-width`   | `24`     | `Metrics.appLabelIconWidth`    | the icon column of a list's labels, so their titles line up                                                                        |
| `app/line-gap`           | `6`      | `Metrics.appLineGap`           | between lines of one thought                                                                                                       |
| `app/page-pad`           | `20`     | `Metrics.appPagePad`           | the screens' side padding                                                                                                          |
| `app/readable-width`     | `672`    | `Metrics.appReadableWidth`     | maximum width of the centred content column on wide screens                                                                        |
| `app/section-gap`        | `24`     | `Metrics.appSectionGap`        | between the home screen's sections                                                                                                 |
| `app/stack-gap`          | `12`     | `Metrics.appStackGap`          | between a section's eyebrow and its content, and between cards                                                                     |
| `app/stat-gap`           | `16`     | `Metrics.appStatGap`           | between the stats in the card, and between its rows                                                                                |
| `card/border`            | `1`      | `Metrics.cardBorder`           | the card's hairline                                                                                                                |
| `emoji/rows`             | `4`      | `Metrics.emojiRows`            | rows of emoji above the category controls                                                                                          |
| `glyph/hit`              | `44`     | `Metrics.glyphHit`             | the keyboard controls touch targets: the HIG's 44 pt square around a size/glyph symbol                                             |
| `key/gap`                | `6`      | `Metrics.keyGap`               | between caps, the iPhone's: half each side is KeyboardKit's cell inset                                                             |
| `key/height`             | `43`     | `Metrics.keyHeight`            | every cap: the iPhone's, measured (apple-geometry-glass-402.json); with row/gap it is KeyboardKit's row height                     |
| `key/min-width`          | `43.333` | `Metrics.keyMinWidth`          | the probe field's height in the app: the iPhone's 123 key at 402 pt                                                                |
| `key/radius`             | `8`      | `Metrics.keyRadius`            | every cap's corner: the iPhone's (fitted 8.17), set on KeyboardKit's button style                                                  |
| `margin/bottom-keys`     | `13`     | `Metrics.marginBottomKeys`     | under the bottom row of caps: the iPhone's; less half a row gap is KeyboardKit's bottom edge inset                                 |
| `margin/glass-host`      | `10`     | `Metrics.marginGlassHost`      | bottom spacing the iOS 26 keyboard container already supplies below the keys                                                       |
| `margin/side`            | `6.5`    | `Metrics.marginSide`           | at the keyboard's sides: the iPhone's cap margin, (402 − 10 letters − 9 gaps) / 2; less half a key gap is KeyboardKit's edge inset |
| `margin/vertical`        | `8.667`  | `Metrics.marginVertical`       | between the bar and the first row of caps: with voicebar/height it is the iPhone's 52.667 pt band above the keys                   |
| `opacity/auto-dark`      | `0.26`   | `Metrics.opacityAutoDark`      | white fill behind the correction on the dark keyboard                                                                              |
| `opacity/auto-light`     | `0.32`   | `Metrics.opacityAutoLight`     | white fill behind the correction on the light keyboard                                                                             |
| `opacity/auto-text`      | `0.81`   | `Metrics.opacityAutoText`      | text over the light correction highlight                                                                                           |
| `opacity/disabled`       | `0.4`    | `Metrics.opacityDisabled`      | disabled controls                                                                                                                  |
| `opacity/divider-dark`   | `0.14`   | `Metrics.opacityDividerDark`   | suggestion dividers on the dark keyboard                                                                                           |
| `opacity/divider-light`  | `0.08`   | `Metrics.opacityDividerLight`  | suggestion dividers on the light keyboard                                                                                          |
| `opacity/hit-area`       | `0.015`  | `Metrics.opacityHitArea`       | keep taps in the menu button’s padding inside the keyboard extension                                                               |
| `opacity/press-brighten` | `0.15`   | `Metrics.opacityPressBrighten` | a key lightens this much while pressed                                                                                             |
| `opacity/term-dark`      | `0.79`   | `Metrics.opacityTermDark`      | suggestion text on the dark keyboard                                                                                               |
| `opacity/term-light`     | `0.76`   | `Metrics.opacityTermLight`     | suggestion text on the light keyboard                                                                                              |
| `row/gap`                | `11`     | `Metrics.rowGap`               | between rows, the iPhone's: half above and half below is KeyboardKit's cell inset                                                  |
| `style/chip-gap`         | `4`      | `Metrics.styleChipGap`         | text inset inside each suggestion                                                                                                  |
| `style/chip-pad`         | `12`     | `Metrics.styleChipPad`         | menu and toolbar padding                                                                                                           |
| `style/row-gap`          | `6`      | `Metrics.styleRowGap`          | between the styles in their row                                                                                                    |
| `term/divider-height`    | `24`     | `Metrics.termDividerHeight`    | vertical rules between suggestions                                                                                                 |
| `term/height`            | `36`     | `Metrics.termHeight`           | classic suggestion height and preset icon column width                                                                             |
| `term/highlight-height`  | `38`     | `Metrics.termHighlightHeight`  | height of the automatic correction on the glass keyboard                                                                           |
| `term/offset`            | `3.667`  | `Metrics.termOffset`           | align suggestions with the system bar above the first row of keys                                                                  |
| `term/pad`               | `14`     | `Metrics.termPad`              | the keyboard menu row inset and corner radius                                                                                      |
| `term/radius`            | `8`      | `Metrics.termRadius`           | spelling suggestion corners                                                                                                        |
| `voicebar/height`        | `44`     | `Metrics.voicebarHeight`       | the bar above the keys (KeyboardKit's toolbar), in the slot Apple's suggestion bar takes: the menu, suggestions, status and mic    |
| `waveform/height`        | `86`     | `Metrics.waveformHeight`       | reserved height while dictating, independent of microphone level                                                                   |
| `waveform/width`         | `126`    | `Metrics.waveformWidth`        | width of the nine-bar Blurt waveform at full size                                                                                  |
| `wordmark/height`        | `22`     | `Metrics.wordmarkHeight`       | —                                                                                                                                  |

<!-- tokens:end metrics -->

The system handles transitions. Reduce Motion keeps the countdown still.

<!-- tokens:begin motion -->

| Token        | Value  | Swift              | Use                                                                                                      |
| ------------ | ------ | ------------------ | -------------------------------------------------------------------------------------------------------- |
| `space-hold` | `0.15` | `Motion.spaceHold` | the space bar's hold before it moves the cursor; a tap on space is under this, so it still types a space |

<!-- tokens:end motion -->

## The app's screens (`BlurtiOS/Sources/`)

The iPhone app stays in portrait. On iPad the app supports all four orientations.
The content column centres at up to 672 pt (`app/readable-width`) and shrinks
with the window. Navigation and backgrounds fill the window.

**Setup** introduces keyboard dictation, voice notes and vocabulary shortcuts alongside
AssemblyAI sign-in and the option to enter an API key in a secure sheet. The key is verified
before saving. Review Dictation Privacy opens the disclosure before the microphone and keyboard
steps. It names AssemblyAI, lists the data sent and links its policy. Dismissing leaves consent
unchecked. Allow enables keyboard dictation once microphone access is granted and never starts a
session on its own. The checklist reads Blurt Keyboard and Full Access separately from iOS at
launch and on each return to the app, even before the keyboard first runs. Finish Later leaves
the remaining steps in Settings. Setup also shows the session switch and return instructions if
a keyboard session starts before setup finishes.

**Navigation** uses a system tab bar for Dictation, Library and Words, each with its own navigation stack.
A toolbar button opens Settings from every tab. The keyboard links to Words and Settings. If following a link would close a changed key-term,
shortcut or style draft, Blurt asks before discarding it. A recovery hop selects Dictation and an incoming
term pack selects Words. The app keeps the consent and import sheets at the root.

**Dictation** leads with the session switch, permission recovery and an explanation of what the
microphone does between dictations. All Time appears after the first dictation and measures
time saved against the phone average of 36 words per minute. Show hours and whole minutes,
using `<1 min` for positive estimates below a minute.
Recent shows up to five saved dictations, newest first, with a one-tap copy action.
It makes room for All Time and the session controls by showing fewer rows on smaller screens.
Both lists use a single-line preview, with two lines for search and accessibility sizes. Tap a preview for the full selectable dictation.
Copy always includes the entire dictation. Its VoiceOver label identifies the row by date and time.
Search previews show the match when it falls after the opening words.
New Voice Note appears in the empty Library, then moves to the toolbar after the first save.
It opens a focused editor. A note can combine typed edits and multiple
keyboard dictations. Save adds a single entry. Cancel asks before discarding text.
Library groups saved text by day and supports search, copy, sharing and deletion.
Deleting the last entry ends Edit mode. The Library uses
the Mac app’s TranscriptStore in the phone app’s own container. It never restores saved
text to the session’s context ring. Deleting an entry also removes its spoken text from the
history used for future requests. A secure field never contributes an entry.

**Words** uses a grouped list with Edit and swipe deletion. The add sheet accepts
comma-separated terms up to the provider limit. Share exports only the saved terms, excluding the supplemental contact list. The shortcut editor
supports creation and editing, rejects duplicate phrases and keeps expansions local.
The editors preserve long pastes and explain limits before saving. Only a changed draft needs
confirmation to discard. Shared lists show which terms are selected and let you toggle them together.

**Settings** groups setup, hands-free dictation, session duration, audio route, transcription,
account, data and app information. Incomplete setup appears first. The completed checklist
collapses below Account. Session Timeout defaults to 5 minutes of inactivity. A saved timeout
takes precedence. The microphone disclosure follows the active idle mode.
Resetting statistics and deleting a custom style require
confirmation anchored to the initiating row. Writing Style opens the list of styles, presets and editors.
Replacing a draft with a preset requires confirmation. The editor preserves over-limit text
until corrected and reports how many trailing characters exceed the UTF-8 limit. Saving a new style activates it.

**App switcher** shows a static, opaque reminder to keep Blurt open while a listening window
is active. The duration comes from the same setting as the session timer.

## Feedback and accessibility

Haptics (`KeyboardModel.haptics`): medium impact on `recording`, light on the
stop, `.success` on pasted/copied, `.error` on error — with one line of words
at most, they are half of the feedback. The click on the mic's tap is
KeyboardKit's, as on every key. The process recording audio plays both DX7 cues.
VoiceOver announces Start dictation or Finish dictation on the same button
(`VoiceState.accessibilityLabel`). Debug builds also announce Open Blurt
when the keyboard needs the app. Its value reports progress or an error.
The mic is hidden from VoiceOver while it cannot accept a new press.
Under Reduce Motion, the waveform still follows the level.

## The two processes, and every number

The app listens and transcribes; the keyboard is a remote control. They talk
over the App Group's `UserDefaults` (payloads as JSON) plus Darwin
notifications that carry nothing and just say "look" (`BlurtiOSCore/BlurtShared.swift`).

| Rule                    | Value                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       | Why                                                                                                                                                                                                      |
| ----------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| presence                | `SharedStore.appHeartbeatInterval` 5 s (the app, while its window is open), `SharedStore.keyboardHeartbeatInterval` 4 s (the keyboard, while on screen); `SharedStore.presenceWindow` 15 s                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  | more than twice a heartbeat, so one missed beat isn't absence; a killed process is absent within seconds                                                                                                 |
| keyboard presence       | one `KeyboardPresenceRecord` under `Key.keyboardPresence` — `processID` (`KeyboardProcess.id`, drawn once per keyboard process), `controllerID` (one per host field), `pid`, `seenAt`, `onScreen` — written on every appearance and every keyboard beat, `onScreen: false` on leaving, and signalled with `Signal.keyboard`; written over its own process's record only, as read the moment before (`SharedStore.writeKeyboardPresence(_:ifOwnedBy:)`; UserDefaults has no compare-and-write), and only while the record is its own controller's                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            | a keyboard leaving in one host must not erase the one that just came up in another, nor the next field's in its own process; the watchdog and the relay read one record (`SharedStore.keyboardOnScreen`) |
| leaving with a stop out | `KeyboardModel.leaveGrace` 1.2 s (`BlurtShared.stopDeadline`): a keyboard leaving the screen with its own release or cancel still out keeps its record on screen until the app's ack settles the stop, or that long, whichever first; with nothing out, presence ends at once                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               | the release command and the `keyboard` signal race: a record already off screen has the owner watchdog release the dictation the command is ending — a second release, logged as a dead keyboard         |
| readiness record        | `listeningState` + the `state` signal: `launchID`, `sequence`, `window`, `idle`, `micLive`, `reason` (`ListeningState`)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     | no stale "ready" after a relaunch or a close; the keyboard decides between a press and a hop from this and nothing else                                                                                  |
| readiness lease         | `ListeningState.lease` 15 s, renewed every `SharedStore.appHeartbeatInterval` (5 s); never `distantFuture`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  | a killed or suspended app reads as absent within 15 s                                                                                                                                                    |
| listening               | `isReady`: window `open` **and** `micLive` **and** the lease not lapsed                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     | a killed app, a phone call or a dead mic, with the window's end still in the future                                                                                                                      |
| session startup         | Publish `opening` with `micLive` false before activating audio. Stop cancels immediately. At `ListeningWindow.openTimeout` 5 s, close with `micBusy` and offer a retry.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     | A stalled start cannot block the switch or advertise a ready microphone. A retry waits for the old start to release the source.                                                                          |
| window lifetime         | `SharedStore.windowMinutes` after the last word (`utteranceEnded`); floor `RecordingLimits.maxAudioSeconds` 1200 s from a recording's start; `ListeningWindowMachine.untilStopped` 0 = until stopped                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        | "Ends after N idle minutes" is literally true, and a short window can't end a long dictation partway                                                                                                     |
| interruption → resume   | a call, Siri or another app's recording ends the utterance (words kept) and pauses the window; resume on `.ended` by polling `source.isOpen` every `ListeningWindow.resumePollStep` 50 ms for `ListeningWindow.resumePoll` 500 ms, never a start from the background, and from the background only while the idle mode is live (a source parked under a dead keeper waits as `needsForeground`); after the poll times out, the heartbeat can recognize a late return of a live source and idle mode; the next foreground can start capture again                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            | the window is never closed over a pause; iOS refuses a recording started from the background                                                                                                             |
| background task         | `BlurtShared.releaseBackgroundTask` 25 s, around an interruption (`ListeningWindow.interruptionTask`, `blurt.interruption`) and from a release to the dictation's terminal phase (`DictationCoordinator.releaseTask`, `blurt.release`)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      | the words of a dictation cut short still land after the host put Blurt in the background                                                                                                                 |
| owner watchdog          | `BlurtShared.ownerWatchdog` 10 s: the owner keyboard's presence not on screen or older than that while a dictation is in flight → one release, words kept; asked every keyboard beat and on the `keyboard` signal; another keyboard's record off screen counts only once it is that old, since it may have landed over the owner's beat                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     | a dead keyboard never leaves the mic on for the `RecordingLimits.autoReleaseSeconds` 1195 s cap                                                                                                          |
| press ack               | `BlurtShared.pressDeadline` 1.2 s: a press with no `CommandAck` (`Key.ack`, `Signal.ack`) and no phase naming it (`PhaseSnapshot.answers`) by then is unanswered (`PressHandshake`): the gate resets, the line says "Tap to open Blurt", and the next tap hops with `unanswered`; the app answers `started`, `busy` (a dictation already in flight: the tap latches onto it) or `notListening` with the record's reason, and the ack is stamped with the app's `launchID`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   | a press is a promise the app has to answer: a gate latched over a press nobody read would hold the next tap                                                                                              |
| stop ack                | `BlurtShared.stopDeadline` 1.2 s: a release or cancel with no ack by then is let go on the keyboard — the gate settles, and the app's watchdog ends the dictation if its keyboard is gone; a terminal phase for the dictation ends the stop sooner                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          | a stop whose answer was lost must not hold the gate over a dictation already over                                                                                                                        |
| command retry           | one resend of the same command — same id, stamp and text — at `KeyboardModel.commandRetryDelay` 600 ms (`PressHandshake.defaultRetryDelay`) with no answer, for a press and for a stop alike; the app answers a resend with the command's original outcome (`CommandRouter`)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                | a missed Darwin notification would leave the gate latched over nothing; the second copy never starts a second dictation                                                                                  |
| hop URLs                | `blurt://start?reason=<FailureReason>` opens a window (`BlurtShared.startURL`, read back by `BlurtShared.hopReason`): `sessionOff`, `needsForeground`, `opening`, `interrupted`, `micBusy`, `micSilent`, `mediaReset`, `noKey`, `noConsent`, `micDenied` and `network` from the app's record or ack, `unanswered` and `suspended` derived by the keyboard; `blurt://setup?need=fullAccess` (`BlurtShared.setupURL`, `BlurtShared.fullAccessNeed`) shows the setup step and opens none                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       | the keyboard says why it hopped; a keyboard without Full Access can't dictate whatever the app does                                                                                                      |
| hop return              | the keyboard resolves the host on appearance (`HostApp.bundleID`, then `KeyboardKitHostPlugin` with Full Access, cancelled on disappearance). `BlurtShared.startURL(reason:host:)` carries it. `SharedStore.takeKeyboardHop` requires the same URL from the App Group, once within 10 s, before trusting `BlurtShared.hopHost`. The app brings the host back (`HostReturn.open`, private) once the window can stay live (`HopReturn.isReady`), immediately under a held mic, on the keeper’s report under Picture in Picture (`idle: pip`), or at `BlurtShared.hopReturnCap` 1.5 s after open. Closing or leaving cancels the return. Refusal offers a named button with a fixed app link where available. Messages uses the bundle id because `sms:` opens a new draft. Unknown hosts keep the iOS back-link hint.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         | a session turned on from the keyboard costs one flash of Blurt and no swipe; the mic never leaves the front before it may                                                                                |
| audio session           | `.playAndRecord` / `.default` / `[.defaultToSpeaker, .allowBluetoothA2DP]` (`SystemAudioSession.baseOptions`), `.allowBluetoothHFP` only with "Use AirPods mic" (`SharedStore.airPodsMic`, off by default); `setAllowHapticsAndSystemSoundsDuringRecording(true)` before `setActive`; `setPreferredInput(builtInMic)` after activation and on every route change unless the opt-in; `setActive(false)` skipped while interrupted; never `.mixWithOthers`, never a keep-alive sound                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          | Typeless's own session, read off a phone log (2026-11-04); music on AirPods stays stereo for the window; deactivating during a call throws                                                               |
| idle keeper             | `-BlurtIdleMode pip` (Debug only, held microphone is the session default): one frame of `PictureInPictureKeeper.frameWidth` 4683 × `frameHeight` 1, a layer `sourceSize` 369 × 0.079 pt, which iOS frames at 112 × 0 pt; the mic opens per dictation                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        | Typeless's shape, read off a phone log (2026-11-04): a Picture in Picture scene gives the process the foreground role a recording's start needs                                                          |
| result freshness        | `KeyboardModel.resultFreshnessWindow` 10 s                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  | a notification held for a suspended keyboard arrives minutes late                                                                                                                                        |
| result addressing       | `ResultAddress` = the field that sent the accepted stop, else the one whose press started the dictation: its keyboard process (`recipient`), `controllerID` and `documentID` (`UITextDocumentProxy.documentIdentifier`); a keyboard inserts only into the field named (`DictationResult.isFor`), and one over another field leaves the words for the clipboard                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              | two live keyboards (two host apps) must not both insert, and words must not follow the user into a field they tapped while waiting (#346)                                                                |
| result delivery         | After insertion the keyboard posts `resultTaken`. The app verifies removal on that signal and every `KeyboardRelayInjector.deliveryPoll` 250 ms. At `KeyboardRelayInjector.deliveryTimeout` 3 s it falls back to the clipboard and “Copied”.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                | "Pasted" is never a guess                                                                                                                                                                                |
| result re-signal        | once, at `KeyboardRelayInjector.resignalAfter` 1 s, if the result is still there                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            | a missed Darwin notification costs a second one, not the words                                                                                                                                           |
| command freshness       | `BlurtShared.commandFreshnessWindow` 10 s                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   | a held press from minutes ago must not start a dictation on resume                                                                                                                                       |
| phase staleness         | notices `PhaseSnapshot.noticeStaleAfter` 3 s (the longest dwell + 1); in flight `PhaseSnapshot.inFlightStaleAfter` 1210 s (`RecordingLimits.maxAudioSeconds` 1200 s + 10)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   | the keyboard reads the snapshot on every appearance                                                                                                                                                      |
| notice dwell            | `PhaseSnapshot.pastedDwell` 1.2 s; `PhaseSnapshot.noticeDwell` 2 s for copied and error                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     | the Mac's 0.8 / 1.6 s, a little longer with no hover                                                                                                                                                     |
| status line             | `VoiceNotice.line` (`KeyboardModel.statusLine`): one line under the mic, or none. Precedence: no Full Access — "Allow Full Access in Settings" (a tap opens the setup); then the phase's own notice — an error's reason, "Copied to clipboard", "Still transcribing…" after `VoiceNotice.transcribingPatience` 3 s of processing (a tap buzzes), the countdown "30 s left" … "1 s left" through the last `VoiceNotice.countdownWindow` 30 s before `RecordingLimits.autoReleaseSeconds`; then the readiness line, one per `FailureReason` (`FailureReason.line`): "Tap to open Blurt" (`sessionOff`, `unanswered`, `suspended`), "Open Blurt to start" (`needsForeground`, `opening`), "Mic paused. Tap to reconnect.", "Mic unavailable. Tap to reconnect.", "No audio. Tap to open Blurt.", "Audio stopped. Tap to open Blurt.", "Connect to AssemblyAI in Blurt", "Review dictation privacy in Blurt", "Allow mic access in Settings", "Offline. Tap to try again." (the one that presses again rather than hopping); nil while the handshake has a press, a dictation or a stop in hand, and while ready and idle. For 2.5 s after a key term is refused at the cap, "Dictionary full. Remove a term in Words." stands in for whichever line would show, its tap unchanged. The strings live in `VoiceNotice.Copy`; a tap on the line does what it says, through `KeyboardModel.tapMic` | the words and the tap never disagree; ready and idle is wordless, as Apple's keyboard is                                                                                                                 |
| held error              | `KeyboardModel.heldError`: the last `.error` phase, kept for the line after `PhaseSnapshot.noticeDwell` 2 s settles the picture back to idle; cleared by the next finger down on the mic, never by time                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     | the words say why until the user acts; the picture settles as the Mac's pill does                                                                                                                        |
| level publish           | every 80 ms while recording — a literal in `DictationCoordinator.observeLevels`, the app side's to name (see the app side's rows below)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     | the element's meter, off the capture path's back                                                                                                                                                         |
| silence watchdog        | `UtteranceFeed.silenceSeconds` 1 s of digital silence (every sample zero) in an open utterance → the source says `silent` → the window pauses with `micSilent`; held off for every start and again on a route change until the first chunk with sound, at most `UtteranceFeed.startGraceSeconds` 3 s                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        | no live route delivers a second of exact zeros; a route coming up, held or parked, delivers them; a dead mic is said, not recorded                                                                       |
| home error              | `HomeStatus.errorDwell` 3 s, cleared sooner by any change of the window's state                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             | a headline about a failure never outlives the session it happened in                                                                                                                                     |
| lexicon refresh         | `KeyboardModel.lexiconRefreshInterval` 3600 s (hourly)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      | thousands of contacts on a keyboard memory budget                                                                                                                                                        |
| the bar                 | `voicebar/height` 44 pt above the keys and `margin/vertical` 8.667 pt to the first row                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      | The menu and mic share a row at rest.                                                                                                                                                                    |
| the mic's place         | `KeyboardLayout.blurt(for:)` leaves Space intact. The mic is always a `glyph/hit` 44 pt circle at the trailing edge of the toolbar.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         | The keyboard opens on letters in ordinary fields.                                                                                                                                                        |
| the visual numbers      | see Metrics and motion above                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                | generated from `Design/tokens.json`; the views carry no literals                                                                                                                                         |
| term packs              | ≤ `TermPack.fileCap` 64 KB, ≤ `KeyTerms.termCap` 100 terms, ≤ `TermPack.lengthCap` 80 characters for name and sender                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        | the request's cap; unbounded input from a stranger                                                                                                                                                       |
| log subsystem           | `BlurtShared.logSubsystem` `com.assemblyai.blurt.iphone`: the app's `HostIdentity.subsystem`, and the keyboard's `KeyboardLog` (`Keyboard`) and `Container` loggers                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         | one predicate reads both processes; the engine's `HostIdentity` is never configured in the keyboard's process, so a logger of its own would write under the Mac app's name                               |

<!-- app-side:begin — the app side's review adds its rows here; every number a named constant -->

**The app side's rows** land here from its review. Until they do, one number
in the table is still a literal in the app: the level publish's 80 ms
(`DictationCoordinator.observeLevels`).

<!-- app-side:end -->

Tests pin the rules that can be pinned (`BlurtiOSTests`: the contract, the
gate, results, spelling, the feed, the layout with the mic, Apple's
geometry, the interaction rules, the voice state, the home's words, the
tokens); anything that gains a number here should gain a line there.
`SessionContractNumbersTests` reads every number in this table off its named
constant, asserts the value the row documents, and greps this section for the
constant's name beside the value the code holds — so a constant that moves
fails until its row says the new number, and a row reworded away from its
constant fails the same way.

## Keyboard scope

Blurt uses KeyboardKit’s free core and UIKit for English spelling and completions.
The emoji palette is local to Blurt. It has no stickers, search or recents. Typing is English only.
