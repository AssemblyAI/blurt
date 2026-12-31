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
    native    share of letters in the reference's own script (Devanagari for Hindi, …)
    ratio     the output's word count over the verbatim transcript's
    judge     an LLM Gateway model's verdict on a romanized output, against the reference:
              transliteration, translation, changed (words dropped/added) or not_romanized

A Roman clip passes at latin >= 0.95 with no marks, every English word kept, few English
function words (`TRANSLATED_SHARE`) and a judge verdict of transliteration; a Native clip passes
when at least half its letters are in the reference's script, so Bengali written in Devanagari
fails. Either fails off `WORD_RATIO` (a summary, a truncation). Pass rates print with a 95%
Wilson interval: at 10 clips a 7/10 is anywhere from 40% to 89%. `fell back` counts clips where
the app would paste the verbatim transcript instead, which in Roman means native script. `stt_latin` is the verbatim transcript's latin
share: near 1, and the clip never tested the rule. `stt native` in the summary is the verbatim
transcript's `native` share: low, and STT (sent no language code) wrote the speech in another
script before the rewrite ever saw it. The judge's reasons are in the `--out` file.

    export ASSEMBLYAI_API_KEY=...
    uv run evals/dictation-prompt/roman_script.py --out roman.json

Cost: clips x languages x modes x 2 transcriptions (80 at the defaults), plus at most one judge
call per Roman output (40; `--judge none` skips them). macOS only, as `live.recorded` is
(`afconvert`).
"""

from __future__ import annotations

import argparse
import csv
import itertools
import json
import os
import re
import sys
import tarfile
import tempfile
import time
import unicodedata
import urllib.error
import urllib.request
from collections import Counter
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path
from typing import BinaryIO

sys.path.insert(0, str(Path(__file__).resolve().parent))

import corpus  # noqa: E402
import live  # noqa: E402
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
    "You must transliterate the whole result into Latin letters; this overrides keeping words as "
    "spoken. Do it even if nothing was cleaned and the text is correct Hindi, Marathi or any "
    "language in its own script; returning it unchanged is wrong. Output only plain ASCII "
    "letters, digits and punctuation: no Devanagari, Bengali, Arabic, Cyrillic, Greek, Tamil or "
    "other non-Latin character, no accented letter, and never another non-Latin script. Go word "
    "by word: spell each non-Latin word by its sound, the casual way people of that language type"
    " it in chat, even if it is in the wrong script, following the written letters without "
    "guessing meaning. One output word per input word, same order, nothing added or dropped. "
    "Transliterating is not translating: never translate any word into English or another "
    "language. Keep English words in English as spoken, and keep the punctuation."
)

#: FLEURS configs: read Wikipedia sentences, recorded, with a `raw_transcription`.
FLEURS = "google/fleurs"
FLEURS_FILES = f"https://huggingface.co/datasets/{FLEURS}/resolve/main/data"
LANGUAGES = ("hi_in", "bn_in")
MODES = ("smart", "fast")
SCRIPTS = ("native", "roman")
_WORD = re.compile(r"[a-z]+(?:'[a-z]+)?")

#: English function words that no casual Hindi or Bengali romanization spells: a translation
#: is full of them, a transliteration has none. Deliberately missing are the ones that are also
#: romanized words — "the" (थे), "is" (इस), "in" (इन), "to" (तो), "or" (और, typed "or").
ENGLISH_FUNCTION_WORDS = frozenset(
    "of and that was were for with which from this these they their there been would into "
    "has have its".split()
)
#: An output's word count against the verbatim transcript's, outside which it was summarized,
#: truncated or padded. Romanizing an Indic sentence keeps its words nearly one for one.
WORD_RATIO = (0.75, 1.33)
#: The share of an output's words in `ENGLISH_FUNCTION_WORDS` that reads as translated.
TRANSLATED_SHARE = 0.1

GATEWAY_URL = "https://llm-gateway.assemblyai.com/v1/chat/completions"
JUDGE_MODEL = "claude-sonnet-5-5"
JUDGE_VERDICTS = ("transliteration", "translation", "changed", "not_romanized")
JUDGE_PROMPT = """\
SOURCE is a speech recognizer's transcript of a dictated sentence, and REFERENCE is what the \
speaker actually read. SOURCE may hold recognition errors, or even be written in the wrong \
script. OUTPUT should be the spoken words written in Roman (Latin) letters: the same words in \
the same order, transliterated, not translated. Recognition errors in SOURCE are not OUTPUT's \
fault: romanizing a misrecognized word as SOURCE has it is fine, and so is fixing it toward \
REFERENCE. Light cleanup (punctuation, capitalization, a dropped filler) is fine too, and an \
English loanword may appear in its English spelling. Call OUTPUT changed only for words it adds, \
drops or rewords that neither SOURCE nor REFERENCE supports.

Classify OUTPUT as one of:
- "transliteration": the same words, romanized
- "translation": rendered into English (or another language) instead, wholly or in part
- "changed": words added, dropped, or reworded beyond light cleanup
- "not_romanized": still largely in the source script

Check word by word if you need to, then end your reply with one line holding only a JSON \
object: {"verdict": "...", "reason": "<one short sentence>"}"""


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


def _script(char: str) -> str:
    """A letter's script, as its Unicode name starts: LATIN, DEVANAGARI, BENGALI, …"""
    return unicodedata.name(char, "").split(" ")[0]


def _native_share(letters: list[str], reference: str) -> float | None:
    """The share of `letters` in the reference's own (most common non-Latin) script.

    None when the reference has no non-Latin letters. This is what tells Bengali kept in
    Bengali from Bengali written in Devanagari, which `latin` alone scores the same.
    """
    scripts = Counter(_script(c) for c in reference if c.isalpha() and not _is_latin(c))
    if not scripts:
        return None
    native = scripts.most_common(1)[0][0]
    return sum(_script(c) == native for c in letters) / len(letters) if letters else 0.0


def _words(text: str) -> list[str]:
    return [word for word in text.split() if any(char.isalpha() for char in word)]


def score(text: str, reference: str, verbatim: str = "") -> dict:
    """Script, diacritics, English-word and length scores for one output (module docstring)."""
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
        "native": _native_share(letters, reference),
        "ratio": len(_words(text)) / len(_words(verbatim)) if _words(verbatim) else None,
        "function_words": _function_share(text),
    }


def _function_share(text: str) -> float:
    """The share of `text`'s words that are English function words (a translation's mark)."""
    words = _WORD.findall(text.lower())
    return sum(word in ENGLISH_FUNCTION_WORDS for word in words) / len(words) if words else 0.0


def passes(script: str, scored: dict) -> bool:
    """Whether an output did what its script setting asks (thresholds in the module docstring)."""
    if not scored["letters"]:
        return False
    ratio = scored.get("ratio")
    if ratio is not None and not WORD_RATIO[0] <= ratio <= WORD_RATIO[1]:
        return False
    if script == "native":
        if scored["native"] is not None:
            return scored["native"] >= 0.5
        return scored["latin"] < 0.5
    return (
        scored["latin"] >= 0.95
        and not scored["marks"]
        and scored["english"] in (None, 1.0)
        and scored.get("function_words", 0.0) < TRANSLATED_SHARE
    )


#: Attempts per gateway call, and the base of the backoff between them: a long search makes
#: thousands of calls, and a 429 or a 5xx blip should cost a wait, not a clip's score.
GATEWAY_ATTEMPTS = 5
GATEWAY_BACKOFF = 2.0


def chat(model: str, system: str | None, user: str, api_key: str, max_tokens: int = 8192) -> str:
    """One LLM Gateway chat completion's text, retrying rate limits, 5xx and timeouts.

    Sends no `temperature`: the gateway's Claude models refuse the field, and for the rewrite
    models leaving it out is what the service does. A 4xx other than 429 raises at once.
    """
    messages = [{"role": "system", "content": system}] if system else []
    body = {"model": model, "max_tokens": max_tokens, "messages": [*messages, _user(user)]}
    request = urllib.request.Request(  # noqa: S310 — fixed https endpoint
        GATEWAY_URL,
        data=json.dumps(body).encode(),
        headers={"Authorization": api_key, "Content-Type": "application/json"},
    )
    attempt = 0
    while True:
        attempt += 1
        try:
            with urllib.request.urlopen(request, timeout=180) as response:  # noqa: S310
                return json.load(response)["choices"][0]["message"]["content"] or ""
        except urllib.error.HTTPError as error:
            if error.code != 429 and error.code < 500 or attempt == GATEWAY_ATTEMPTS:
                detail = error.read().decode("utf-8", "replace")[:300]
                raise OSError(f"gateway returned {error.code} for {model}: {detail}") from error
        except (urllib.error.URLError, TimeoutError):
            if attempt == GATEWAY_ATTEMPTS:
                raise
        time.sleep(GATEWAY_BACKOFF * 2 ** (attempt - 1))


def _user(content: str) -> dict:
    return {"role": "user", "content": content}


def judge(verbatim: str, output: str, model: str, api_key: str, reference: str = "") -> dict:
    """An LLM's verdict on whether `output` romanizes what was said, word for word.

    Judged against the `reference` (what the speaker read), shown `verbatim` (what the rewrite
    was given) as well: judged against `verbatim` alone, a rewrite repairing a garbled
    transcript — Bengali speech that STT wrote as Devanagari, a Marathi "आणि" for "and" —
    reads as "changed", which marked three of ten good Bengali outputs (2026-12-07).

    The check the scores cannot make: an all-Latin output may be an English translation, or a
    romanization that dropped half the sentence. The verdict is one of `JUDGE_VERDICTS`, or None
    with the error as the reason when the gateway fails or answers off-format — an unjudged clip
    is counted as such rather than failed.
    """
    user = f"SOURCE:\n{verbatim}\n\nREFERENCE:\n{reference}\n\nOUTPUT:\n{output}"
    content = ""
    try:
        # Room to check word by word first: at 200 tokens most replies were cut off before
        # the verdict, or came back empty (2026-12-07, claude-sonnet-5-5).
        content = chat(model, JUDGE_PROMPT, user, api_key, max_tokens=2048)
        # The last object naming a verdict: any working-out comes before it.
        found = re.findall(r"\{[^{}]*\"verdict\"[^{}]*\}", content)
        verdict = json.loads(found[-1]) if found else {}
    except (OSError, ValueError, KeyError, IndexError) as error:
        return {"verdict": None, "reason": f"judge failed: {error}"}
    if verdict.get("verdict") not in JUDGE_VERDICTS:
        return {"verdict": None, "reason": f"judge answered off-format: {content[-200:]}"}
    return {"verdict": verdict["verdict"], "reason": str(verdict.get("reason", ""))}


def wilson(passed: int, total: int, z: float = 1.96) -> tuple[float, float]:
    """The 95% Wilson interval on a pass rate: how far a 3- or 10-clip rate can be trusted."""
    if not total:
        return (0.0, 1.0)
    rate = passed / total
    centre = (rate + z * z / (2 * total)) / (1 + z * z / total)
    spread = z * ((rate * (1 - rate) + z * z / (4 * total)) / total) ** 0.5 / (1 + z * z / total)
    return (max(0.0, centre - spread), min(1.0, centre + spread))


def _open(url: str) -> BinaryIO:
    """A FLEURS repo file, streamed (the token, when there is one, only raises rate limits)."""
    token = corpus.hf_token()
    headers = {"Authorization": f"Bearer {token}"} if token else {}
    request = urllib.request.Request(url, headers=headers)
    return urllib.request.urlopen(request, timeout=90)  # noqa: S310 — fixed https endpoint


def _transcriptions(language: str) -> dict[str, dict]:
    """The test split's TSV, keyed by audio file name: id, file, raw transcription, …"""
    with _open(f"{FLEURS_FILES}/{language}/test.tsv") as response:
        lines = response.read().decode("utf-8").splitlines()
    rows = {}
    for fields in csv.reader(lines, delimiter="\t"):
        if len(fields) >= 3 and fields[2].strip():
            rows[fields[1]] = {"id": int(fields[0]), "file": fields[1], "raw": fields[2]}
    return rows


def clips(language: str, count: int) -> list[dict]:
    """`count` FLEURS test clips with a transcription, one per sentence, audio kept on disk.

    Not the datasets-server rows API the other corpora use: FLEURS stores each split as one
    Parquet row group with the audio inline, past that API's 300 MB scan limit (HTTP 422 for
    any page size). So this reads the repo's own TSV and audio tarball, streaming the tarball
    and stopping at the `count`th clip rather than downloading all ~250 MB. Picked clips and
    their order persist in `picked.json`, so a rerun reads nothing and scores the same clips.
    """
    directory = corpus.cache_root() / "blurt-evals" / "fleurs" / language / "test"
    manifest = directory / "picked.json"
    picked: list[dict] = json.loads(manifest.read_text("utf-8")) if manifest.exists() else []
    if len(picked) < count:
        by_file = _transcriptions(language)
        seen = {row["id"] for row in picked}
        directory.mkdir(parents=True, exist_ok=True)
        with (
            _open(f"{FLEURS_FILES}/{language}/audio/test.tar.gz") as response,
            tarfile.open(fileobj=response, mode="r|gz") as archive,
        ):
            for member in archive:
                row = by_file.get(Path(member.name).name)
                if not member.isfile() or row is None or row["id"] in seen:
                    continue
                extracted = archive.extractfile(member)
                assert extracted is not None  # a regular file always extracts
                (directory / row["file"]).write_bytes(extracted.read())
                picked.append(row)
                seen.add(row["id"])
                if len(picked) == count:
                    break
        manifest.write_text(json.dumps(picked, ensure_ascii=False), "utf-8")
    return [
        {"id": row["id"], "raw_transcription": row["raw"], "audio": str(directory / row["file"])}
        for row in picked[:count]
    ]


def _arms(
    language: str, row: dict, pcm: bytes, mode: str, script: str, api_key: str, judge_model: str
) -> dict:
    """One clip through `/live` under one mode and script, scored and, if romanized, judged.

    Only a Roman output that is already Latin goes to the judge: anything else has failed on
    script alone, and the judge's verdict would add a call without changing the result.
    """
    sent = instruction(mode, script)
    response = live.transcribe(pcm, api_key, sent, rewrite_mode=mode)
    verbatim = response.get("text", "")
    output = paste(verbatim, response.get("llm_response"), sent)
    scored = score(output, row["raw_transcription"], verbatim)
    verdict: dict = {"verdict": None, "reason": None}
    if judge_model != "none" and script == "roman" and scored["latin"] >= 0.95:
        verdict = judge(verbatim, output, judge_model, api_key, row["raw_transcription"])
    passed = passes(script, scored) and verdict["verdict"] in (None, "transliteration")
    return (
        {"language": language, "id": row.get("id"), "mode": mode}
        | {"script": script, "output": output, "verbatim": verbatim}
        | {"llm_error": response.get("llm_error"), **scored}
        | {"stt_latin": score(verbatim, "")["latin"]}
        | {"stt_native": score(verbatim, row["raw_transcription"])["native"]}
        | {"fell_back": output != (response.get("llm_response") or "").strip()}
        | {"judge": verdict["verdict"], "judge_reason": verdict["reason"]}
        | {"passed": passed}
    )


def run(
    rows: dict[str, list[dict]],
    modes: list[str],
    api_key: str,
    jobs: int = 8,
    judge_model: str = JUDGE_MODEL,
) -> list[dict]:
    """Every clip through `/live` once per mode and script, the same audio for each arm.

    The requests run `jobs` at a time — each is a full round trip of STT plus a rewrite, and
    they are independent — and the results keep the clip, mode, script order regardless.
    """
    work = []
    with tempfile.TemporaryDirectory(prefix="blurt-roman-") as directory:
        for language, picked in rows.items():
            for row in picked:
                pcm = live.recorded(row["audio"], Path(directory))
                work += [(language, row, pcm, mode, script) for mode in modes for script in SCRIPTS]
    with ThreadPoolExecutor(max_workers=max(1, jobs)) as pool:
        futures = [pool.submit(_arms, *arm, api_key, judge_model) for arm in work]
        for done, future in enumerate(as_completed(futures), 1):
            future.result()  # raise the first failure now, not after every request
            print(f"  {done}/{len(futures)} requests done", flush=True)
        return [future.result() for future in futures]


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
        stt = [r["stt_native"] for r in rows if r.get("stt_native") is not None]
        stt_native = f"  stt native {sum(stt) / len(stt):.2f}" if stt else ""
        low, high = wilson(passed, len(rows))
        off_length = sum(
            r.get("ratio") is not None and not WORD_RATIO[0] <= r["ratio"] <= WORD_RATIO[1]
            for r in rows
        )
        # A judge failure leaves a reason and no verdict; a clip never sent to it leaves neither.
        verdicts = Counter(
            r.get("judge") or "unjudged"
            for r in rows
            if r.get("judge") != "transliteration"
            and (r.get("judge") is not None or r.get("judge_reason"))
        )
        judged = ", ".join(f"{name} {count}" for name, count in sorted(verdicts.items()))
        lines.append(
            f"{' '.join(key):<20} pass {passed}/{len(rows)} ({low:.0%}-{high:.0%})  "
            f"latin {latin:.2f}  with marks {marked}  off length {off_length}  "
            f"fell back {fell_back}  llm_error {errors}{stt_native}"
            + (f"  judge: {judged}" if judged else "")
        )
    return lines


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--languages", nargs="+", default=list(LANGUAGES), help="FLEURS configs")
    parser.add_argument("--modes", nargs="+", choices=MODES, default=list(MODES))
    parser.add_argument("--clips", type=int, default=10, help="clips per language")
    parser.add_argument("--out", help="write every clip's outputs and scores here (JSON)")
    parser.add_argument("--jobs", type=int, default=8, help="requests in flight at once")
    parser.add_argument(
        "--judge",
        default=JUDGE_MODEL,
        help="LLM Gateway model that checks each romanized output is a transliteration, not a "
        "translation or a rewrite ('none' skips it and its calls)",
    )
    args = parser.parse_args(argv)
    api_key = os.environ.get("ASSEMBLYAI_API_KEY")
    if not api_key:
        raise SystemExit("ASSEMBLYAI_API_KEY is not set (used for the dictation API)")
    live.require_tools()
    rows = {language: clips(language, args.clips) for language in args.languages}
    results = run(rows, args.modes, api_key, args.jobs, args.judge)
    if args.out:
        Path(args.out).write_text(
            json.dumps(results, ensure_ascii=False, indent=1) + "\n", encoding="utf-8"
        )
    print("\n".join(summarize(results)))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
