<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/images/blurt-logo-dark.png" />
    <img src=".github/images/blurt-logo.png" alt="Blurt" width="240" />
  </picture>
</h1>

<p align="center">
  <strong>Dictation for Mac, iPhone, and iPad</strong><br />
  Tap a key, speak, and Blurt puts clean, punctuated text at your cursor.
</p>

<p align="center">
  <a href="https://github.com/AssemblyAI/blurt/releases/latest/download/Blurt.dmg"><strong>Download for Mac</strong></a>
  · <a href="https://testflight.apple.com/join/rbC3JhtD"><strong>iPhone &amp; iPad beta</strong></a>
</p>

<p align="center">
  <img src=".github/images/blurt.png" width="580" alt="Blurt on Mac showing custom keys for rewriting and composing above the searchable Library" />
</p>

## Your first dictation

[Blurt](https://www.assemblyai.com/blurt) is free and open source. It uses AssemblyAI to
transcribe your speech and clean up false starts. You’ll need an internet connection and an
AssemblyAI account or [API key](https://www.assemblyai.com/dashboard/api-keys). Usage counts
toward the connected account.

### Mac

1. [Download Blurt.dmg](https://github.com/AssemblyAI/blurt/releases/latest/download/Blurt.dmg)
   for macOS 15 or later. Open it and drag **Blurt** into **Applications**.
2. Open Blurt and choose **Sign In…** or **Use an API Key…**. Allow **Microphone** access
   to record your voice and **Accessibility** access to paste into other apps.
3. Click in a message or document. Tap <kbd>Right&nbsp;Command&nbsp;⌘</kbd>, speak, then tap again to
   paste. You can also hold the key while you talk and release it to finish.

Press <kbd>Esc</kbd> before the text appears to cancel. If you see **Copied to clipboard**,
press <kbd>⌘V</kbd> where you want the text. After a successful paste, Blurt restores your
previous clipboard contents.

### iPhone and iPad

1. [Install Blurt through TestFlight](https://testflight.apple.com/join/rbC3JhtD) on iOS or
   iPadOS 18 or later. Connect to AssemblyAI, review **Dictation Privacy**, and allow microphone access.
2. In **Settings → General → Keyboard → Keyboards**, tap **Add New Keyboard** and choose **Blurt**.
   Then turn on **Allow Full Access** in **Settings → Apps → Blurt → Keyboards**.
   Full Access lets the keyboard connect to AssemblyAI and share dictations with the app.
3. In a text field, hold the globe key and choose **Blurt**. Tap the green microphone to start,
   the checkmark to insert your words, or **×** to cancel.

#### Take a voice note

In the Blurt app, choose **Library → New Voice Note**. Type or dictate several passages,
edit them, then tap **Save** to keep them together as one searchable note.

<p align="center">
  <img src=".github/images/blurt-keyboard.png" width="285" alt="A new voice note on iPhone with the Blurt keyboard prompting for Full Access" />
  <img src=".github/images/blurt-library.png" width="285" alt="The saved Saturday at the lake note in the iPhone Library" />
</p>

If the microphone is gray and the keyboard says **Allow Full Access in Settings**, go to
**Settings → Apps → Blurt → Keyboards** and turn on **Allow Full Access**.

## Make dictation your own

On Mac, open **Settings → Vocabulary**. On iPhone and iPad, open **Words**.

- **Key terms** help Blurt spell names and jargon. Add “Kubernetes” or a teammate’s last name.
- **Text shortcuts** turn a spoken phrase into saved text. For example, say “my booking link”
  to insert your calendar URL. Blurt expands the phrase on your device.

For a writing style, try “Use short sentences and put each action item on its own line.”
Save it in **Settings → Styles** on Mac or **Settings → Writing Style** on iPhone and iPad.
Turn off **Enhanced transcripts** to insert the original transcript.

On Mac, pick a style in the main window or give it a dedicated key in **Settings → Keys**.
You can also use Shortcuts, Raycast, or a Stream Deck. For a style named Email, open
`blurt://dictate?style=Email` once to start and again to finish. Use `blurt://dictate`
for the style selected in Blurt.

## More ways to use Blurt on Mac

### Voice shortcuts

Select a passage and tap <kbd>Left&nbsp;Option&nbsp;⌥</kbd> to hear it read aloud. To try the actions
below, assign each one a key in **Settings → Keys**, then use it as you would the dictation key.

| Action                    | Try it                                                 |
| ------------------------- | ------------------------------------------------------ |
| Rewrite Selection         | Select a paragraph and say “Make this two sentences.”  |
| Compose From Instructions | “Write a quick reply to Maya saying I’ll pack lunch.”  |
| Ask About Selection       | Highlight a proposal and ask “What are the deadlines?” |
| Control Your Mac          | “Move this window to the left half of the screen.”     |

### Transcribe a meeting or file

Click **Record** to see a live transcript of your voice and the audio playing on your Mac.
**Auto-record meetings** is off by default. You can turn it on in **Settings → General**.
For an existing recording, drop an audio or video file onto Blurt or press <kbd>⌘O</kbd>.

Open a transcript in the **Library** and click the sparkles in the toolbar to generate
**Meeting Notes**, a **Summary**, or a **To-Do List**. Press <kbd>⌘F</kbd> in the Library to
find a phrase, or select an entry and press <kbd>⌘C</kbd> to copy it.

## Privacy

### What Blurt sends to AssemblyAI

Blurt sends audio as you speak. Canceling stops insertion but can’t recall audio already sent.
The request can include your key terms, writing style instructions, recent dictations,
and text just before the cursor. On iPhone and iPad, key terms can include contact names.
The keyboard starts recording when you tap the microphone and stops when you finish,
cancel, or leave the keyboard.

On Mac, ordinary dictation excludes the app name, window title, field label, and selected
text. Other actions use additional information.

- Reading, rewriting, or asking about a selection sends the selected text.
- **Compose From Instructions** can include the app name. **Control Your Mac** can also
  include the window title and the labels of controls on screen.
- Blurt uploads files and recordings for transcription and sends transcript text to generate
  titles, summaries, and notes.

Blurt sends no usage analytics or crash reports. Requests to AssemblyAI include the app
and operating system versions without an installation ID.

### What Blurt saves on your device

Blurt stores your API key in the Keychain and dictation text in the **Library**. Ordinary
dictation doesn’t save audio. On Mac, recordings and read-aloud clips include audio.
You can delete entries in the Library. Turning on **Developer mode** in **Settings → Advanced**
on Mac also saves local logs that can include transcripts and surrounding text.

On Mac, text dictated in one app can go to AssemblyAI as context for a later dictation in
another app. Quitting Blurt clears that temporary history and leaves your Library intact.
Blurt skips recognized password fields when reading text and saving dictations. If Blurt
can’t tell whether a field is secure, it saves the dictation but leaves it out of future
dictation context.

See AssemblyAI’s [Privacy Policy](https://www.assemblyai.com/legal/privacy-policy) and
[Terms of Service](https://www.assemblyai.com/legal/terms-of-service).

## Build from source

For a local Mac build, install Xcode 26 or later, [Homebrew](https://brew.sh), and an
Apple Development certificate. The [contributing guide](./CONTRIBUTING.md) covers signing
and setup.

```sh
git clone https://github.com/AssemblyAI/blurt.git
cd blurt
scripts/bootstrap.sh
scripts/dev-build.sh
open -a "Blurt Dev"
```

Blurt Dev installs alongside Blurt with its own settings, credentials, and Library.
Run `swift test` for the Swift package tests or `scripts/check.sh` for the full local check.
See the [iPhone and iPad guide](./App/BlurtiOS/README.md) to build the app and keyboard.

Both apps share [BlurtEngine](./Sources/BlurtEngine/README.md), a Swift package with no
external dependencies. [BlurtAssemblyAI](./Sources/BlurtAssemblyAI/README.md) connects it to
the standalone [AssemblyAI Swift SDK](./Sources/AssemblyAI/README.md). The
[architecture guide](./ARCHITECTURE.md) follows a dictation from microphone to cursor.

[Report a bug](https://github.com/AssemblyAI/blurt/issues) ·
[Report a security issue](./SECURITY.md) · [MIT license](./LICENSE)
