#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11,<3.15"
# dependencies = ["gepa"]
# ///
"""Search for the best Roman-script rule: only `CleanupInstruction.romanScriptRule` moves.

The Script setting's Roman option appends one rule to the cleanup instruction (after the styled
base and the custom-style preamble). `roman_script.py` measures the shipped rule; this searches
for a better one with GEPA (the optimizer `optimize_cleanup_prompt.py` runs through DSPy), and
holds everything else in the instruction byte for byte as the app sends it.

Corpus (built once, cached under `~/.cache/blurt-evals/roman-rule/`):

    fleurs     FLEURS read speech in 12 languages people type in Latin letters, through the real
               `/v1/transcribe/live` STT: formal, and short on English words
    codemixed  the casual, English-laced dictation the setting is for (`roman_codemixed.json`,
               written by an LLM, spoken by macOS voices in 5 languages, through the same STT)

Each clip runs in both rewrite modes, through the gateway models the service uses for them
(Smart `gemma-4-31b`, Fast `qwen3.5-4b-32k-fast`): the instruction as system message, the STT
transcript as user message. That stand-in agrees with `/live` on whether an output came back
romanized on 37 of 40 Roman outputs (2026-12-07), and makes a candidate cost two cheap LLM
calls per clip instead of an upload; `--final` confirms the winner on `/live` itself.

Scoring (`grade`): Latin share, a judge verdict (`roman_script.judge`, against what was said),
diacritics, English words kept, length against the transcript and English function words, rolled
into one number per clip with the reasons as GEPA's feedback. A proposal is gated
(`gate`): one ASCII paragraph, no quotes or example words — a rewrite that matches text in the
instruction is discarded by `RewriteGrounding`, so an example word would turn a one-word
dictation of it into a pasted native-script transcript.

    export ASSEMBLYAI_API_KEY=...
    uv run evals/dictation-prompt/optimize_roman_rule.py --budget 3000 --out roman-rule.json

macOS only for the corpus build (`afconvert`, `say`); later runs read the cache.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import sys
import tempfile
import threading
from collections import defaultdict
from collections.abc import Callable
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import corpus  # noqa: E402
import live  # noqa: E402
import roman_script as rs  # noqa: E402

#: The gateway models behind each rewrite mode (the service's own, per the user, 2026-11-18).
MODELS = {"smart": "gemma-4-31b", "fast": "qwen3.5-4b-32k-fast"}
REFLECTION_MODEL = "claude-opus-5-5"
FLEURS_LANGUAGES = (
    "hi_in",
    "bn_in",
    "mr_in",
    "gu_in",
    "pa_in",
    "ta_in",
    "te_in",
    "ur_pk",
    "ru_ru",
    "uk_ua",
    "ar_eg",
    "el_gr",
)
#: macOS voices that read each code-mixed language's own script aloud.
VOICES = {"hi": "Lekha", "ru": "Milena", "uk": "Lesya", "ar": "Majed", "el": "Melina"}
#: Clips per language in each split, taken in this order from each language's clips.
SPLITS = {"train": 6, "val": 4, "test": 8}
CODEMIXED = Path(__file__).with_name("roman_codemixed.json")

#: What each judge verdict leaves of a clip's credit.
VERDICT_CREDIT = {"transliteration": 1.0, "changed": 0.6, "not_romanized": 0.2, "translation": 0.1}
#: A Latin output the judge could not rule on keeps this much: likely fine, but unproven.
UNJUDGED_CREDIT = 0.8
#: Longest rule a proposal may be; the GEPA winner shipped on 2026-12-07 is 871 characters.
MAX_RULE = 900
_EXAMPLE_MARKERS = re.compile(r"\be\.g\b|\bi\.e\b|for example|for instance|such as", re.I)


def cache_dir() -> Path:
    return corpus.cache_root() / "blurt-evals" / "roman-rule"


def compose(mode: str, rule: str) -> str:
    """The instruction the app would send in `mode` with Roman on, `rule` in the shipped one's place."""
    shipped = rs.instruction(mode, "roman")
    assert shipped.endswith(rs.ROMAN_SCRIPT_RULE)
    return shipped[: -len(rs.ROMAN_SCRIPT_RULE)] + rule


# --------------------------------------------------------------------------------------------
# Corpus
# --------------------------------------------------------------------------------------------

CODEMIXED_PROMPT = """\
Write {count} short messages someone might dictate to their phone or computer in {language}, \
the way bilingual people really talk: everyday {language} with English words mixed in where \
speakers naturally use them (work, tech, apps, brands, times, places). Vary them: chat replies, \
work updates, reminders, plans, a question or two; 6 to 25 words each. Write the {language} \
words in the {script} script and the English words in English spelling, as one would type it \
with both keyboards. No translations, no transliteration, no numbering.

Reply with only a JSON array of strings."""
_SCRIPTS = {
    "hi": ("Hindi", "Devanagari"),
    "ru": ("Russian", "Cyrillic"),
    "uk": ("Ukrainian", "Cyrillic"),
    "ar": ("Arabic (Egyptian colloquial)", "Arabic"),
    "el": ("Greek", "Greek"),
}


def write_codemixed(api_key: str, count: int, model: str = REFLECTION_MODEL) -> list[dict]:
    """Generate the code-mixed sentences once, for `CODEMIXED` (kept in the repo thereafter)."""
    sentences = []
    for language, (name, script) in _SCRIPTS.items():
        prompt = CODEMIXED_PROMPT.format(count=count, language=name, script=script)
        reply = rs.chat(model, None, prompt, api_key, max_tokens=16000)
        found = re.search(r"\[.*\]", reply, re.S)
        texts = json.loads(found.group(0)) if found else []
        sentences += [{"language": language, "text": str(text)} for text in texts[:count]]
    return sentences


def _transcribe(pcm: bytes, api_key: str) -> str:
    """The STT transcript `/live` returns for `pcm` (the rewrite is not wanted here)."""
    return str(live.transcribe(pcm, api_key, None).get("text", ""))


def build_corpus(api_key: str, per_language: int, jobs: int = 8) -> list[dict]:
    """Every clip's reference and STT transcript, transcribing only what the cache lacks."""
    path = cache_dir() / "corpus.json"
    cached: dict[str, dict] = json.loads(path.read_text("utf-8")) if path.exists() else {}
    wanted: list[tuple[dict, object]] = []
    for language in FLEURS_LANGUAGES:
        for row in rs.clips(language, per_language):
            item = {"key": f"fleurs/{language}/{row['id']}", "source": "fleurs"}
            item |= {"language": language, "reference": row["raw_transcription"]}
            wanted.append((item | {"audio": row["audio"]}, ("audio", row["audio"])))
    mixed = json.loads(CODEMIXED.read_text("utf-8")) if CODEMIXED.exists() else []
    counts: dict[str, int] = defaultdict(int)
    for sentence in mixed:
        language = sentence["language"]
        counts[language] += 1
        if counts[language] > per_language:
            continue
        digest = hashlib.sha256(sentence["text"].encode()).hexdigest()[:12]
        item = {"key": f"codemixed/{language}/{digest}", "source": "codemixed"}
        item |= {"language": language, "reference": sentence["text"]}
        wanted.append((item, ("say", sentence["text"], VOICES[language])))

    lock = threading.Lock()

    def fill(entry: tuple[dict, object]) -> None:
        item, how = entry
        if item["key"] in cached:
            return
        with tempfile.TemporaryDirectory(prefix="blurt-roman-rule-") as directory:
            if how[0] == "audio":  # type: ignore[index]
                pcm = live.recorded(how[1], Path(directory))  # type: ignore[index]
            else:
                pcm = live.synthesize(how[1], Path(directory), how[2])  # type: ignore[index]
        verbatim = _transcribe(pcm, api_key)
        with lock:
            cached[item["key"]] = item | {"verbatim": verbatim}

    with ThreadPoolExecutor(max_workers=max(1, jobs)) as pool:
        list(pool.map(fill, wanted))
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(cached, ensure_ascii=False, indent=1), "utf-8")
    return [cached[item["key"]] for item, _ in wanted if cached[item["key"]]["verbatim"].strip()]


def split(items: list[dict]) -> dict[str, list[dict]]:
    """Each split's (clip, mode) instances: per source and language, clips in order."""
    groups: dict[tuple[str, str], list[dict]] = defaultdict(list)
    for item in items:
        groups[(item["source"], item["language"])].append(item)
    splits: dict[str, list[dict]] = {name: [] for name in SPLITS}
    for group in groups.values():
        start = 0
        for name, size in SPLITS.items():
            for item in group[start : start + size]:
                splits[name] += [{"item": item, "mode": mode} for mode in MODELS]
            start += size
    return splits


# --------------------------------------------------------------------------------------------
# Scoring
# --------------------------------------------------------------------------------------------

#: A judge as the scorers call it: (verbatim, output, reference) -> `roman_script.judge`'s verdict.
JudgeFn = Callable[[str, str, str], dict]


class Judge:
    """`roman_script.judge`, cached by what it is shown and persisted between runs."""

    def __init__(self, model: str, api_key: str, path: Path | None = None):
        self.model, self.api_key = model, api_key
        self.path = path or cache_dir() / f"judge-{model}.json"
        self.lock = threading.Lock()
        self.cache: dict[str, dict] = (
            json.loads(self.path.read_text("utf-8")) if self.path.exists() else {}
        )

    def __call__(self, verbatim: str, output: str, reference: str) -> dict:
        # The prompt too: a reworded judge must not answer from its predecessor's verdicts.
        parts = (rs.JUDGE_PROMPT, verbatim, output, reference)
        key = hashlib.sha256("\0".join(parts).encode()).hexdigest()
        with self.lock:
            if key in self.cache:
                return self.cache[key]
        verdict = rs.judge(verbatim, output, self.model, self.api_key, reference)
        if verdict["verdict"] is not None:  # a failure is worth asking again next time
            with self.lock:
                self.cache[key] = verdict
        return verdict

    def save(self) -> None:
        with self.lock:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            self.path.write_text(json.dumps(self.cache, ensure_ascii=False), "utf-8")


def _expected_english(item: dict) -> set[str]:
    """The reference's English words that STT delivered in Latin letters.

    Only those are the rewrite's to keep: one STT already misheard or wrote in the native
    script (the synthetic voices garble a few, "Costco" heard as "Krestkau") is lost before
    the rule acts, and blaming the rule for it would teach the search to guess.
    """
    heard = set(rs._WORD.findall(item["verbatim"].lower()))
    return set(rs._WORD.findall(item["reference"].lower())) & heard


def grade(item: dict, rewrite: str, sent: str, verdict: dict | None) -> tuple[float, list[str]]:
    """One clip's credit in [0, 1] and, for the reflector, what cost it the rest."""
    output = rs.paste(item["verbatim"], rewrite, sent)
    if output != rewrite.strip():
        return 0.0, [
            "The app discarded this rewrite (empty, or matching text in the instruction) and "
            "pasted the native-script transcript instead."
        ]
    scored = rs.score(output, item["reference"], item["verbatim"])
    issues = []
    latin = scored["latin"]
    credit = 1.0 if latin >= 0.95 else 0.5 * latin
    if latin < 0.95:
        issues.append(f"Only {latin:.0%} of its letters are Latin: it was not fully romanized.")
    name = (verdict or {}).get("verdict")
    if name:
        credit *= VERDICT_CREDIT[name]
        if name != "transliteration":
            issues.append(f"Judged {name}: {verdict['reason']}")  # type: ignore[index]
    elif latin >= 0.9:
        credit *= UNJUDGED_CREDIT
    if scored["marks"]:
        credit -= 0.15
        issues.append(f"It has {scored['marks']} diacritic or accent mark(s); none are allowed.")
    missing = sorted(_expected_english(item) - set(rs._WORD.findall(output.lower())))
    if missing:
        credit -= 0.3 * len(missing) / len(_expected_english(item))
        issues.append(f"English words not kept in English spelling: {', '.join(missing)}.")
    ratio = scored["ratio"]
    if ratio is not None and not rs.WORD_RATIO[0] <= ratio <= rs.WORD_RATIO[1]:
        credit -= 0.2
        issues.append(f"It has {ratio:.2f}x the transcript's word count: words added or dropped.")
    if scored["function_words"] >= rs.TRANSLATED_SHARE:
        credit -= 0.3
        issues.append("It reads as an English translation (full of English function words).")
    return max(0.0, min(1.0, credit)), issues


def rollout(instance: dict, rule: str, api_key: str, judge: JudgeFn) -> dict:
    """One clip through one mode's model with `rule`, graded."""
    item, mode = instance["item"], instance["mode"]
    sent = compose(mode, rule)
    try:
        rewrite = rs.chat(MODELS[mode], sent, item["verbatim"], api_key)
    except OSError as error:
        return instance | {"rewrite": "", "score": 0.0, "issues": [f"rewrite failed: {error}"]}
    output = rs.paste(item["verbatim"], rewrite, sent)
    verdict = None
    if output == rewrite.strip() and rs.score(output, "")["latin"] >= 0.9:
        verdict = judge(item["verbatim"], output, item["reference"])
    score, issues = grade(item, rewrite, sent, verdict)
    return instance | {"rewrite": rewrite, "score": score, "issues": issues}


def evaluate(
    rule: str, instances: list[dict], api_key: str, judge: JudgeFn, jobs: int = 16
) -> list[dict]:
    """Every instance under `rule`, in order, `jobs` at a time."""
    with ThreadPoolExecutor(max_workers=max(1, jobs)) as pool:
        return list(pool.map(lambda instance: rollout(instance, rule, api_key, judge), instances))


def breakdown(results: list[dict]) -> dict[str, float]:
    """Mean credit overall and by mode, by source and by language."""
    groups: dict[str, list[float]] = defaultdict(list)
    for result in results:
        item = result["item"]
        for key in ("all", result["mode"], item["source"], item["language"]):
            groups[key].append(result["score"])
    return {key: sum(scores) / len(scores) for key, scores in sorted(groups.items())}


# --------------------------------------------------------------------------------------------
# Proposals
# --------------------------------------------------------------------------------------------

REFLECTION_PROMPT = """\
You are improving one rule inside the instruction a dictation app sends to an LLM that cleans \
up speech-to-text transcripts. The rule is only sent when the user picked "Roman letters": it \
asks for words from languages not normally written in the Latin alphabet (Hindi, Bengali, \
Russian, Arabic, Greek, Tamil, ...) to come out in Latin letters, spelled the casual way \
people type that language in chat, while English words stay English and nothing is translated.

The same rule goes to two models: a small 4B model (Fast mode, the default) and a 31B model \
(Smart mode). The transcript it acts on may be in any script, sometimes the wrong one (Bengali \
speech written in Devanagari), and may mix English words in. Everything else in the instruction \
is fixed. Here is the full instruction as sent in Fast mode, with the current rule at its end:

```
{instruction}
```

The current rule:

```
{rule}
```

Here are clips the rule was tried on, with the model's output, a score from 0 to 1 and what \
cost it:

{records}

Write an improved rule. Find out what made the failing outputs fail, especially in Fast mode, \
and fix it without breaking what passes. Hard constraints, or the rule is rejected:
- One paragraph of plain ASCII English, at most {max_rule} characters.
- No quotation marks and no example words or phrases (no e.g., such as, for example): the app \
throws away any output that matches text in the instruction, so an example word would turn a \
dictation of that word into a failure. Naming languages or scripts is fine.
- It must still say not to translate, and to keep English words in English.

Think it through, then give the new rule alone inside one ``` block."""


def gate(rule: str) -> str | None:
    """Why `rule` cannot ship (see `REFLECTION_PROMPT`'s constraints), or None if it can."""
    if not rule.strip():
        return "it is empty"
    if len(rule) > MAX_RULE:
        return f"it is {len(rule)} characters, over {MAX_RULE}"
    if "\n" in rule.strip():
        return "it is more than one paragraph"
    if not rule.isascii():
        return "it has non-ASCII characters"
    if any(mark in rule for mark in '"`'):
        return "it has quotation marks"
    if _EXAMPLE_MARKERS.search(rule):
        return "it gives examples"
    lower = rule.lower()
    if "translat" not in lower or "english" not in lower:
        return "it no longer says to keep English and not to translate"
    return None


def _record(result: dict) -> str:
    item = result["item"]
    issues = " ".join(result["issues"]) or "None: a full pass."
    return (
        f"- {item['language']} ({item['source']}), {result['mode']} mode, score "
        f"{result['score']:.2f}\n  Transcript: {item['verbatim']}\n  Output: "
        f"{result['rewrite'].strip()}\n  Feedback: {issues}"
    )


def propose(
    rule: str, results: list[dict], api_key: str, model: str = REFLECTION_MODEL, attempts: int = 4
) -> str:
    """A reflected rewrite of `rule` from `results`, re-asked until it passes `gate`.

    Returns `rule` itself when every attempt is gated: GEPA then sees no change and moves on.
    """
    prompt = REFLECTION_PROMPT.format(
        instruction=compose("fast", rule),
        rule=rule,
        records="\n".join(map(_record, results)),
        max_rule=MAX_RULE,
    )
    for _ in range(attempts):
        try:
            reply = rs.chat(model, None, prompt, api_key, max_tokens=32000)
        except OSError as error:
            print(f"  proposal failed: {error}", flush=True)
            continue
        blocks = re.findall(r"```(?:\w*\n)?(.*?)```", reply, re.S)
        proposal = " ".join(blocks[-1].split()) if blocks else ""
        problem = gate(proposal)
        if problem is None:
            return proposal
        prompt += f"\n\nYour last proposal was rejected because {problem}. Try again."
    return rule


# --------------------------------------------------------------------------------------------
# Search and report
# --------------------------------------------------------------------------------------------


def search(  # pragma: no cover — drives GEPA over the network; run for real, not in tests
    splits: dict[str, list[dict]], api_key: str, judge: Judge, budget: int, jobs: int
) -> list[str]:
    """GEPA over the rule alone; the distinct candidates it found, best on validation first."""
    import gepa  # noqa: PLC0415 — the one third-party dependency, needed only here
    from gepa.core.adapter import EvaluationBatch  # noqa: PLC0415

    class Adapter:
        propose_new_texts = None

        def evaluate(self, batch, candidate, capture_traces=False):
            results = evaluate(candidate["rule"], batch, api_key, judge, jobs)
            judge.save()
            return EvaluationBatch(
                outputs=[r["rewrite"] for r in results],
                scores=[r["score"] for r in results],
                trajectories=results if capture_traces else None,
            )

        def make_reflective_dataset(self, candidate, eval_batch, components_to_update):
            return {"rule": eval_batch.trajectories}

    def proposer(candidate, reflective_dataset, components_to_update):
        new = propose(candidate["rule"], list(reflective_dataset["rule"]), api_key)
        print(f"  proposed: {new}", flush=True)
        return {"rule": new}

    result = gepa.optimize(
        seed_candidate={"rule": rs.ROMAN_SCRIPT_RULE},
        trainset=splits["train"],
        valset=splits["val"],
        adapter=Adapter(),
        custom_candidate_proposer=proposer,
        reflection_minibatch_size=12,
        max_metric_calls=budget,
        run_dir=str(cache_dir() / f"gepa-{budget}"),
        display_progress_bar=False,
        seed=0,
    )
    ranked = sorted(
        zip(result.candidates, result.val_aggregate_scores, strict=True), key=lambda c: -c[1]
    )
    for candidate, val in ranked:
        print(f"  val {val:.3f}: {candidate['rule']}", flush=True)
    return list(dict.fromkeys(candidate["rule"] for candidate, _ in ranked))


def confirm(
    rule: str, instances: list[dict], api_key: str, judge: JudgeFn, jobs: int
) -> list[dict]:
    """`rule` on the real `/live` route: fresh STT and the service's own rewrite, graded."""

    def one(instance: dict) -> dict:
        item, mode = instance["item"], instance["mode"]
        sent = compose(mode, rule)
        with tempfile.TemporaryDirectory(prefix="blurt-roman-live-") as directory:
            if item["source"] == "fleurs":
                pcm = live.recorded(item["audio"], Path(directory))
            else:
                pcm = live.synthesize(item["reference"], Path(directory), VOICES[item["language"]])
        try:
            response = live.transcribe(pcm, api_key, sent, rewrite_mode=mode)
        except live.Unavailable as error:
            return instance | {"rewrite": "", "score": 0.0, "issues": [str(error)]}
        heard = item | {"verbatim": response.get("text", "")}
        rewrite = response.get("llm_response") or ""
        output = rs.paste(heard["verbatim"], rewrite, sent)
        verdict = None
        if output == rewrite.strip() and rs.score(output, "")["latin"] >= 0.9:
            verdict = judge(heard["verbatim"], output, item["reference"])
        score, issues = grade(heard, rewrite, sent, verdict)
        return instance | {"item": heard, "rewrite": rewrite, "score": score, "issues": issues}

    with ThreadPoolExecutor(max_workers=max(1, jobs)) as pool:
        return list(pool.map(one, instances))


def report(name: str, rule: str, results: list[dict]) -> list[str]:
    """A rule's test lines: mean credit by slice, and full passes with a Wilson interval."""
    scores = breakdown(results)
    passed = sum(r["score"] >= 0.99 for r in results)
    low, high = rs.wilson(passed, len(results))
    lines = [f"{name}: {rule}", f"  full passes {passed}/{len(results)} ({low:.0%}-{high:.0%})"]
    keys = list(scores)
    lines += [
        "  " + "  ".join(f"{k} {scores[k]:.3f}" for k in keys[start : start + 7])
        for start in range(0, len(keys), 7)
    ]
    return lines


def main(argv: list[str] | None = None) -> int:  # pragma: no cover — the CLI over `search`
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--budget", type=int, default=3000, help="GEPA metric calls")
    parser.add_argument("--jobs", type=int, default=16, help="model calls in flight")
    parser.add_argument("--judge", default=rs.JUDGE_MODEL, help="LLM Gateway judge model")
    parser.add_argument("--write-codemixed", type=int, metavar="N", help="regenerate the set")
    parser.add_argument("--candidates", nargs="*", help="rules to test instead of searching")
    parser.add_argument("--final", action="store_true", help="confirm the best rule on /live")
    parser.add_argument("--out", help="write every rule's test results here (JSON)")
    args = parser.parse_args(argv)
    api_key = os.environ.get("ASSEMBLYAI_API_KEY")
    if not api_key:
        raise SystemExit("ASSEMBLYAI_API_KEY is not set (dictation API and LLM Gateway)")
    if args.write_codemixed:
        sentences = write_codemixed(api_key, args.write_codemixed)
        CODEMIXED.write_text(json.dumps(sentences, ensure_ascii=False, indent=1) + "\n", "utf-8")
        print(f"wrote {len(sentences)} sentences to {CODEMIXED}")
        return 0
    live.require_tools()
    per_language = sum(SPLITS.values())
    splits = split(build_corpus(api_key, per_language))
    print({name: len(instances) for name, instances in splits.items()}, flush=True)
    judge = Judge(args.judge, api_key)
    rules = (
        args.candidates
        if args.candidates is not None
        else search(splits, api_key, judge, args.budget, args.jobs)
    )
    rules = list(dict.fromkeys([rs.ROMAN_SCRIPT_RULE, *rules]))[:4]
    tested = {}
    for index, rule in enumerate(rules):
        results = evaluate(rule, splits["test"], api_key, judge, args.jobs)
        tested[rule] = results
        print("\n".join(report("shipped" if index == 0 else f"#{index}", rule, results)))
    judge.save()
    best = max(rules, key=lambda rule: breakdown(tested[rule])["all"])
    confirmed = {}
    if args.final:
        for rule in dict.fromkeys([rs.ROMAN_SCRIPT_RULE, best]):
            confirmed[rule] = confirm(rule, splits["test"], api_key, judge, args.jobs)
            name = "shipped" if rule == rs.ROMAN_SCRIPT_RULE else "best"
            print("\n".join(report(f"/live {name}", rule, confirmed[rule])))
        judge.save()
    if args.out:
        payload = {"best": best, "gateway": tested, "live": confirmed}
        Path(args.out).write_text(
            json.dumps(payload, ensure_ascii=False, indent=1) + "\n", encoding="utf-8"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
