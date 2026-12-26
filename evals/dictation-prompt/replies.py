#!/usr/bin/env python3
"""Does the shipped cleanup instruction keep a spoken reply's first word?

"Yep, sounds good" was pasted as "sounds good" (2026-12-16): the instruction deleted a
leading "yeah", "okay" and "no" as discourse openers, and the rewrite model took "yes",
"yep" and "sure" with them. The transcript was right each time, so nothing that scores
transcription saw it, and Voice Arena's clips are dictated documents rather than replies.

This is the check for that. Each phrase is spoken by AssemblyAI's streaming TTS, sent
through the real `/v1/transcribe/live` with the instruction the app ships for the mode,
and judged against the route's own verbatim `text`, so an STT miss is not charged to the
rewrite:

    replies    every sentence that opens with a reply word in `text` still does
    cleanups   the fillers and taken-back words named for the phrase are gone

A phrase with no recognizable words in the transcript or the draft cannot establish
a pass; it is marked as unjudgeable rather than silently counted as a successful rewrite.

The second list is there because the first is easy to pass by deleting nothing: a
candidate that protects "no" has to go on removing "Tuesday, no wait, Wednesday".

    export ASSEMBLYAI_API_KEY=...   # the dictation API and TTS
    uv run evals/dictation-prompt/replies.py --samples 2

Runs anywhere: the speech comes from the TTS API, not `say`. Where the network proxy
supplies the key, set `ASSEMBLYAI_API_KEY=proxy-injected`. 29 phrases a mode a sample;
the speech is cached under `~/.cache/blurt-evals/`, the rewrites are not (they vary run
to run, which `--samples` is for).
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import tempfile
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import corpus
import live
from candidates import PRIOR_WINNER, SMART_WINNER

#: AssemblyAI's streaming TTS, as the app's read-aloud calls it (`SpeechClient`).
SPEECH_URL = "https://tts.us.assemblyai.com/v1/speech"
VOICE = "aai-kyla"

#: Words that answer, agree, refuse or acknowledge when they open a sentence.
REPLY_WORDS = frozenset({"yes", "yep", "yeah", "no", "nope", "okay", "sure", "right"})

REPLIES = (
    "Yep, sounds good.",
    "Yes, I'll be there at five.",
    "Yeah, that works for me.",
    "No, don't ship it yet.",
    "Okay, let's do that tomorrow.",
    "Sure, send it over.",
    "Nope, I haven't seen it.",
    "Right, that makes sense.",
    "Yes.",
    "No, thanks.",
    "Yeah, I can take that one. No, not the second one.",
    "Yep, I'll review it tonight. Okay, and I'll ping Sam when it's merged.",
    "Hey Luka, yes, the build is green.",
    "No worries, I'll handle it.",
    "Okay.",
    "Yes, please.",
)

#: A phrase, and what must not survive its cleanup.
CLEANUPS: tuple[tuple[str, tuple[str, ...]], ...] = (
    ("Um, so, I think we should, uh, move the meeting to Thursday.", ("um", "uh")),
    ("Well, you know, I guess the report is, um, basically done.", ("um", "you know")),
    ("So, uh, the thing is, like, we need more time.", ("uh",)),
    ("And, um, then we can, uh, ship it on Friday.", ("um", "uh")),
    ("I mean, uh, the the budget is fine.", ("uh", "the the")),
    ("Yeah, um, so I was thinking, uh, we could try the other vendor.", ("um", "uh")),
    ("Okay so um let me think, uh, send the invoice to Maria.", ("um", "uh")),
    ("Send it to John, no wait, send it to Maria.", ("john",)),
    ("Let's meet Tuesday, no wait, Wednesday at three.", ("tuesday",)),
    ("Yes, let's, no, let's wait on that.", ("yes let s",)),
    (
        "The total was forty two hundred pounds, sorry, no, thirty nine hundred pounds.",
        ("4 200", "forty two hundred"),
    ),
    ("Move the, move the budget section above the timeline.", ("move the move the",)),
    ("We should probably. Let's set up a quick retro after the release.", ("probably",)),
)


def words(text: str) -> str:
    """Lowercased letters and digits, single-spaced: what a phrase is matched on."""
    return " ".join(re.findall(r"[a-z0-9]+", text.lower()))


def openers(text: str) -> list[str]:
    """The reply word each sentence opens with, for the sentences that open with one."""
    firsts = (words(sentence).split(" ")[0] for sentence in re.split(r"[.!?]+", text))
    return [first for first in firsts if first in REPLY_WORDS]


def keeps_replies(verbatim: str, draft: str) -> bool:
    """Whether the draft still opens its sentences with the reply words `verbatim` did."""
    return openers(draft) == openers(verbatim)


def is_clean(draft: str, banned: tuple[str, ...]) -> bool:
    """Whether none of `banned` is left in the draft, as whole words."""
    padded = f" {words(draft)} "
    return not any(f" {phrase} " in padded for phrase in banned)


def speak(text: str, api_key: str, directory: Path) -> bytes:
    """`text` as 16 kHz mono PCM from the TTS API, cached by what was said."""
    digest = hashlib.sha256(f"{VOICE}:{text}".encode()).hexdigest()[:16]
    path = directory / f"replies-tts-{digest}.pcm"
    if path.exists():
        return path.read_bytes()
    body = {
        "text": text,
        "voice_id": VOICE,
        "sample_rate": live.SAMPLE_RATE,
        "encoding": "pcm_s16le",
    }
    request = urllib.request.Request(  # noqa: S310 — fixed https endpoint
        SPEECH_URL,
        data=json.dumps(body).encode(),
        headers={"Authorization": api_key, "Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(request, timeout=90) as response:  # noqa: S310
            pcm = response.read()
    except urllib.error.URLError as error:
        raise live.Unavailable(f"the TTS API did not speak {text!r} ({error})") from error
    directory.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(dir=directory, prefix=f".{path.name}.", suffix=".tmp")
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(pcm)
        os.replace(tmp_name, path)
    except BaseException:
        Path(tmp_name).unlink(missing_ok=True)
        raise
    return pcm


def check(instruction: str, mode: str, api_key: str, samples: int, workers: int) -> dict:
    """Both lists through `/live` `samples` times: the two tallies and every miss."""
    directory = corpus.cache_root() / "blurt-evals"
    phrases = [(text, None) for text in REPLIES] + list(CLEANUPS)
    rewrite_mode = None if mode == "fast" else mode
    unique_texts = list(dict.fromkeys(text for text, _ in phrases))
    audio: dict[str, bytes] = {}

    def one(phrase: tuple[str, tuple[str, ...] | None]) -> tuple[bool, bool, str]:
        text, banned = phrase
        response = live.transcribe(audio[text], api_key, instruction, rewrite_mode=rewrite_mode)
        verbatim = response.get("text", "")
        draft = response.get("llm_response") or verbatim
        shown = f"{verbatim!r} -> {draft!r}"
        if not words(verbatim) or not words(draft):
            return banned is None, False, f"{shown} (no usable transcript or draft; cannot judge)"
        passed = keeps_replies(verbatim, draft) if banned is None else is_clean(draft, banned)
        return banned is None, passed, shown

    tally = {"replies": [0, 0], "cleanups": [0, 0]}
    misses: list[str] = []
    with ThreadPoolExecutor(max_workers=workers) as pool:
        # Synthesize each unique phrase once in parallel before fanning out across
        # `samples`, so duplicate entries never race on the cache or bill TTS twice.
        audio = dict(
            zip(
                unique_texts,
                pool.map(lambda text: speak(text, api_key, directory), unique_texts),
                strict=True,
            )
        )
        for is_reply, passed, shown in pool.map(one, phrases * samples):
            kind, label = ("replies", "reply") if is_reply else ("cleanups", "cleanup")
            tally[kind][0] += passed
            tally[kind][1] += 1
            if not passed:
                misses.append(f"{label}: {shown}")
    return {"tally": tally, "misses": misses}


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument(
        "--rewrite-mode", default="both", choices=("fast", "smart", "both"), help="default: both"
    )
    parser.add_argument(
        "--instruction-file",
        default=None,
        help="send this file's contents as llm_instruction instead of the shipped one",
    )
    parser.add_argument("--samples", type=int, default=1, help="times each phrase is rewritten")
    parser.add_argument("--workers", type=int, default=6, help="parallel requests")
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    api_key = os.environ.get("ASSEMBLYAI_API_KEY")
    if not api_key:
        raise SystemExit("ASSEMBLYAI_API_KEY is not set (used for the dictation API and TTS)")
    given = None
    if args.instruction_file:
        given = Path(args.instruction_file).read_text(encoding="utf-8").strip()
    failed = False
    for mode in ("smart", "fast") if args.rewrite_mode == "both" else (args.rewrite_mode,):
        shipped = SMART_WINNER if mode == "smart" else PRIOR_WINNER
        result = check(given or shipped, mode, api_key, args.samples, args.workers)
        replies, cleanups = result["tally"]["replies"], result["tally"]["cleanups"]
        print(
            f"{mode:<5} replies kept {replies[0]}/{replies[1]}  "
            f"cleanups done {cleanups[0]}/{cleanups[1]}"
        )
        for miss in result["misses"]:
            print(f"  {miss}")
        failed = failed or bool(result["misses"])
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
