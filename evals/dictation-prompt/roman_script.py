#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11"
# dependencies = []
# ///
"""Does the Script setting's Roman option romanize? Scored on recorded non-Latin-script speech.

Roman appends one rule to the cleanup instruction (`CleanupInstruction.romanScriptRule`): the
route has no script field and Blurt sends no language code, so whether the rewrite model follows
it is an empirical question. This plays FLEURS read speech through the real `/v1/transcribe/live`
route with the app's Native instruction and its Roman one, in each rewrite mode (sent explicitly,
as the app does), and scores what the app would paste (`paste`: the rewrite, else `text`):

    latin     share of letters in Latin script (by Unicode name)
    marks     diacritics on Latin letters, which the rule forbids
    english   share of the reference's Latin-script words kept, where it has any

A Roman clip passes at latin >= 0.95 with no marks and every English word kept; a Native clip
passes when it stays in its own script (latin < 0.5). `fell back` counts clips where the app
would paste the verbatim transcript instead, which in Roman means native script. `stt_latin` is
the verbatim transcript's latin share: near 1, and the clip never tested the rule. Translation is
not scored (an English translation is all Latin): read the `--out` outputs before trusting a pass.

    export ASSEMBLYAI_API_KEY=...
    uv run evals/dictation-prompt/roman_script.py --out roman.json

Cost: clips x languages x modes x 2 transcriptions (80 at the defaults). macOS only, as
`live.recorded` is (`afconvert`).
"""

from __future__ import annotations

import argparse
import itertools
import json
import os
import re
import sys
import tempfile
import unicodedata
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import corpus  # noqa: E402
import live  # noqa: E402
import voicearena  # noqa: E402
from candidates import PRIOR_WINNER, SMART_WINNER  # noqa: E402

#: `CleanupInstruction`'s constants for a styled request, byte for byte (a test reads the Swift).
PRESERVATION_RULE = (
    "Preserve the original punctuation, capitalization, and spacing on every word you keep."
)
STYLED_PRESERVATION_RULE = (
    "Keep punctuation, capitalization, and spacing unless the style below says otherwise."
)
CUSTOM_STYLE_PREAMBLE = (
    "\n\nThen apply these style preferences from the user to the result — where they conflict "
    "with the rules above, the preferences win:\n"
)
ROMAN_SCRIPT_RULE = (
    "Write every word from a language not normally written in the Latin alphabet in Roman "
    "letters instead, spelled the casual way people type that language in chat messages, with "
    "no diacritics or accent marks. Keep English words as spoken, and do not translate."
)

#: FLEURS configs: read Wikipedia sentences, recorded, with a `raw_transcription`.
FLEURS = "google/fleurs"
LANGUAGES = ("hi_in", "bn_in")
MODES = ("smart", "fast")
SCRIPTS = ("native", "roman")
_WORD = re.compile(r"[a-z]+(?:'[a-z]+)?")


def instruction(mode: str, script: str) -> str:
    """`CleanupInstruction.sendable(appending: nil, mode:, script:)`, as the app sends it."""
    base = SMART_WINNER if mode == "smart" else PRIOR_WINNER
    if script == "native":
        return base
    styled = base.replace(PRESERVATION_RULE, STYLED_PRESERVATION_RULE)
    return styled + CUSTOM_STYLE_PREAMBLE + ROMAN_SCRIPT_RULE


def _normalized(text: str) -> str:
    """`RewriteGrounding.normalized`: lowercased letters, marks and digits, single-spaced."""
    kept = (c if unicodedata.category(c)[0] in "LMN" else " " for c in text.lower())
    return " ".join("".join(kept).split())


def paste(verbatim: str, rewrite: str | None, sent: str) -> str:
    """What the app pastes: `AssemblyAITranscriber.chooseTranscript` with enhanced on.

    The rewrite, trimmed, unless it is empty or `RewriteGrounding.isSpeech` rejects it as a
    run of the instruction; then the verbatim transcript.
    """
    rewritten = (rewrite or "").strip()
    words = _normalized(rewritten)
    if not verbatim.strip() or not words or f" {words} " in f" {_normalized(sent)} ":
        return verbatim
    sentences = (_normalized(part) for part in re.split(r"[.\n:;]", sent))
    echoed = any(len(s) >= 12 and f" {s} " in f" {words} " for s in sentences)
    return verbatim if echoed else rewritten


def _is_latin(char: str) -> bool:
    return unicodedata.name(char, "").startswith("LATIN ")


def score(text: str, reference: str) -> dict:
    """Script, diacritics and English-word scores for one output (see the module docstring)."""
    letters = [char for char in text if char.isalpha()]
    marks, after_latin = 0, False
    for char in unicodedata.normalize("NFD", text):
        if unicodedata.combining(char):
            marks += after_latin
        else:
            after_latin = _is_latin(char)
    english = set(_WORD.findall(reference.lower()))
    kept = english & set(_WORD.findall(text.lower()))
    return {
        "letters": len(letters),
        "latin": sum(map(_is_latin, letters)) / len(letters) if letters else 0.0,
        "marks": marks,
        "english": len(kept) / len(english) if english else None,
    }


def passes(script: str, scored: dict) -> bool:
    """Whether an output did what its script setting asks (thresholds in the module docstring)."""
    if not scored["letters"]:
        return False
    if script == "native":
        return scored["latin"] < 0.5
    return scored["latin"] >= 0.95 and not scored["marks"] and scored["english"] in (None, 1.0)


def clips(language: str, count: int) -> list[dict]:
    """The first `count` test rows of a FLEURS config that carry audio and a transcription."""
    source = corpus.Source(
        key=f"fleurs-{language}",
        dataset=FLEURS,
        config=language,
        split="test",
        cache_rows=False,  # the rows carry signed audio URLs, which expire
    )
    rows = corpus._rows_via_api(source, count)
    usable = (r for r in rows if voicearena.audio_url(r) and r.get("raw_transcription"))
    return list(itertools.islice(usable, count))


def run(rows: dict[str, list[dict]], modes: list[str], api_key: str) -> list[dict]:
    """Every clip through `/live` once per mode and script, the same audio for each arm."""
    results = []
    with tempfile.TemporaryDirectory(prefix="blurt-roman-") as directory:
        for language, picked in rows.items():
            for row in picked:
                pcm = live.recorded(str(voicearena.audio_url(row)), Path(directory))
                for mode, script in itertools.product(modes, SCRIPTS):
                    sent = instruction(mode, script)
                    response = live.transcribe(pcm, api_key, sent, rewrite_mode=mode)
                    verbatim = response.get("text", "")
                    output = paste(verbatim, response.get("llm_response"), sent)
                    scored = score(output, row["raw_transcription"])
                    results.append(
                        {"language": language, "id": row.get("id"), "mode": mode}
                        | {"script": script, "output": output, "verbatim": verbatim}
                        | {"llm_error": response.get("llm_error"), **scored}
                        | {"stt_latin": score(verbatim, "")["latin"]}
                        | {"fell_back": output != (response.get("llm_response") or "").strip()}
                        | {"passed": passes(script, scored)}
                    )
                print(f"  {language} {row.get('id')}: done")
    return results


def summarize(results: list[dict]) -> list[str]:
    """One line per language, mode and script: pass rate, mean latin share, failures by cause."""
    lines = []
    for key, group in itertools.groupby(
        sorted(results, key=lambda r: (r["language"], r["mode"], r["script"])),
        key=lambda r: (r["language"], r["mode"], r["script"]),
    ):
        rows = list(group)
        passed = sum(r["passed"] for r in rows)
        latin = sum(r["latin"] for r in rows) / len(rows)
        marked = sum(r["marks"] > 0 for r in rows)
        errors = sum(r["llm_error"] is not None for r in rows)
        fell_back = sum(r["fell_back"] for r in rows)
        lines.append(
            f"{' '.join(key):<20} pass {passed}/{len(rows)}  latin {latin:.2f}  "
            f"with marks {marked}  fell back {fell_back}  llm_error {errors}"
        )
    return lines


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--languages", nargs="+", default=list(LANGUAGES), help="FLEURS configs")
    parser.add_argument("--modes", nargs="+", choices=MODES, default=list(MODES))
    parser.add_argument("--clips", type=int, default=10, help="clips per language")
    parser.add_argument("--out", help="write every clip's outputs and scores here (JSON)")
    args = parser.parse_args(argv)
    api_key = os.environ.get("ASSEMBLYAI_API_KEY")
    if not api_key:
        raise SystemExit("ASSEMBLYAI_API_KEY is not set (used for the dictation API)")
    live.require_tools()
    rows = {language: clips(language, args.clips) for language in args.languages}
    results = run(rows, args.modes, api_key)
    if args.out:
        Path(args.out).write_text(json.dumps(results, ensure_ascii=False, indent=1) + "\n")
    print("\n".join(summarize(results)))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
