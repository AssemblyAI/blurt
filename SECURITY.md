# Security Policy

Thanks for helping keep Blurt and its users safe.

## Reporting a vulnerability

Please report security issues **privately** — don't open a public issue, PR, or
discussion for anything exploitable.

Use GitHub's private reporting: go to the
[Security tab](https://github.com/AssemblyAI/blurt/security) and click
**Report a vulnerability**. That opens a private advisory visible only to the
maintainer and you.

Please include:

- what the issue is and where it lives (file, function, or feature),
- how to reproduce it, and
- the impact you think it has.

You'll get an acknowledgement, and we'll work with you on a fix and disclosure
timeline. This is a nights-and-weekends project, so responses are best-effort
rather than on a guaranteed clock — thanks for your patience.

## Scope

Blurt captures audio during an active dictation session, and while the main
window's **Record** button is recording — which captures your microphone _and_
everything the Mac plays, streams it to AssemblyAI's realtime API, and saves an
`.m4a` under `~/Library/Application Support`. With **Auto-record meetings** on
(Settings › General, off by default), that recording also starts by itself when
a meeting app takes the microphone, or when a browser has held the microphone
while playing audio for 30 seconds — a browser tab can't be told apart from
outside, so a non-call page doing both that long counts too. The menu bar icon
shows whenever such a recording is capturing. Blurt sends audio to
[AssemblyAI](https://www.assemblyai.com) to transcribe, and stores your API key
in the macOS Keychain. Issues in
AssemblyAI's service belong to
[AssemblyAI](https://www.assemblyai.com/docs); report those to them. Issues in
how Blurt handles audio, the API key, the clipboard, or the accessibility
permissions it uses are in scope here.

Blurt sends no telemetry — no crash reporting, no analytics, and no usage
tracking. The only network traffic the app produces is the audio it sends to
AssemblyAI (dictations, and recordings as described above) and the update
check: Sparkle fetches `appcast.xml` from the
latest GitHub Release and, when you install an update, downloads the DMG it
names. Sparkle verifies the EdDSA signature on that feed and on each update
against the public key built into the app before installing anything, on top of
the Developer ID signature and notarization.

## Verifying a download

Every Blurt release is signed with the project's Developer ID (team
`B2VQF7Q2QY`) and notarized by Apple. macOS checks that a download is signed and
notarized by _some_ identified developer; to check it is this one, look at the
Team ID:

```sh
codesign -dv --verbose=2 /Applications/Blurt.app 2>&1 | grep TeamIdentifier
# TeamIdentifier=B2VQF7Q2QY
```

## Supported versions

Blurt ships as a rolling release — fixes land in the latest
[release](https://github.com/AssemblyAI/blurt/releases/latest). Please make sure
you're on the newest build before reporting.
