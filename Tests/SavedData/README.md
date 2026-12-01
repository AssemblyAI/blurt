# Saved data from past releases

What a past release left on a user's disk, frozen, so the engine tests can read it through today's
code. A store that stops reading its old data fails nothing at launch: an unknown history entry is
skipped (`TranscriptStore` decodes entry by entry), and a setting that won't decode reads back as its
default. To the user, both look like lost data. These samples are what catch it.

| File               | What it is                                                         | Read by                     |
| ------------------ | ------------------------------------------------------------------ | --------------------------- |
| `defaults.plist`   | The defaults domain, as `defaults export` writes it (types kept)   | `SavedSettingsFixtureTests` |
| `history.json`     | `~/Library/Application Support/Blurt/history.json`                 | `SavedHistoryFixtureTests`  |
| `dictations.jsonl` | `~/Library/Logs/Blurt/dictations.jsonl`, the developer-mode corpus | `SavedHistoryFixtureTests`  |

Each folder is named for the release that wrote it, and holds only what that release changed:

- `v0.1.39`: the keys before style profiles (the single `CustomStyle` field), and fn as the trigger
  key, which later releases move off at launch.
- `v0.1.53`: the dictation log once `stt_prompt` replaced `turns`. Its keys have only been added to
  since.
- `v0.1.57`: style profiles over the old field, the activation, a pinned microphone, text shortcuts.
- `v0.1.65`: per-key actions (the first `TriggerKeyStyles` map), the read-aloud settings, the rewrite
  mode.
- `v0.1.73`: every setting the latest release saved, its history, and its log.

The history file is generated, not typed: `SavedTranscript` as v0.1.67 (the first release with a
history) declared it, encoded with that release's encoder. It is unchanged through v0.1.73.

## When you change what Blurt saves

A new settings key, history field or kind, or dictation-log key, or a changed encoding of any of them:

1. **Add a sample to `next/`**, written the way your change writes it: a `defaults.plist` holding only
   the new keys, a `history.json` with an entry that sets the new field, a `dictations.jsonl` line.
   The tests fail until one exists: every `DefaultsKey`, every `SavedTranscript` field and kind,
   and every log key needs a sample in some snapshot.
2. **Keep every older sample readable.** If one stops decoding, the fix goes in the reader, as a
   migration or a fallback, never in the sample.
3. **Retiring a settings key?** List it in `SavedSettingsFixtureTests.retired` with what became of it.
   A key a past release saved that is neither read nor listed fails the suite. That is the point to
   decide whether its value needs carrying over.

`scripts/release-bump.sh` renames `next/` for the version it ships in and adds its files to
`SHA256SUMS`.

## Never edit a released sample

`SHA256SUMS` pins every file under `v*/`, and `scripts/check.sh` (`--portable` too, so the push gate)
fails if one changes. Editing a sample until the test passes makes the test forget the users still
holding that data. Add a new snapshot instead.

Samples hold no personal data: fake text, `/private/tmp` paths, made-up ids.
