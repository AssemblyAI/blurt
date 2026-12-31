#!/usr/bin/env python3
# /// script
# requires-python = ">=3.10,<3.15"
# dependencies = ["dspy>=3.0,<3.5", "gepa"]
# ///
# DSPy is capped below 3.5: 3.5.0 (2026-11-10) reworked its LM layer, and every
# `openai/<model>` call through the LLM Gateway then fails with "Not found" — qwen and
# gemma alike — while 3.4.1 works. Lift the cap only after re-checking a gateway call.
# GEPA is named because program.py imports it directly: DSPy requires it only below
# Python 3.15, and GEPA itself supports nothing newer — hence the Python cap too.
# Unpinned, so DSPy's own exact pin picks the version.
"""Find the best cleanup instruction for Blurt's dictation request.

What this optimizes
-------------------
Blurt sends one `POST /v1/transcribe/live` per utterance. The request's
`config.stt_prompt` steers *transcription* and carries prior text only, never
instructions — a settled decision, see AGENTS.md; `config.llm_instruction` asks the service to
run an LLM rewrite over the verbatim transcript — that rewrite is what removes disfluencies
and fixes punctuation before the text is pasted. Blurt sends `candidates.PRIOR_WINNER`
for Fast and `candidates.SMART_WINNER` for Smart. This script searches for a candidate
to compare with the selected baseline on recorded speech.

How it measures that
--------------------
By default it uses a **real paired corpus**: `nyra`, which ships each utterance twice
— as the speaker said it and as they meant it — from Switchboard conversations whose
disfluencies trained annotators marked by hand.
Candidates are scored on how closely their output restores the intended side
(`metrics.py`). `--source builtin` swaps in a bundled sample made disfluent
synthetically (`disfluency.py`) for the offline path. See `corpus.py` for what each
source can and cannot measure.

Usage
-----
    # The defaults are a full GEPA run over nyra plus the Voice Arena dictation set,
    # through a small model behind the AssemblyAI LLM Gateway, evolving
    # candidates.PRIOR_WINNER with a frontier model doing the reflection.
    export OPENAI_API_KEY=$ASSEMBLYAI_API_KEY
    uv run evals/dictation-prompt/optimize_cleanup_prompt.py

    # Cheap sanity check first: rank the hand-written candidates, no search.
    uv run evals/dictation-prompt/optimize_cleanup_prompt.py --optimizer none --limit 100

    # No network and no API key — checks the pipeline end to end.
    python3 evals/dictation-prompt/optimize_cleanup_prompt.py --source builtin --dry-run

    # Against a frontier model on its own endpoint instead of the gateway.
    ANTHROPIC_API_KEY=... uv run evals/dictation-prompt/optimize_cleanup_prompt.py \
      --model anthropic/claude-opus-5 --api-base "" --reflection-model anthropic/claude-opus-5

What gates a winner
-------------------
No length limit: `config.llm_instruction` is no longer capped (re-probed 2026-11-18 in
both rewrite modes; see `candidates.py`). What still disqualifies an instruction is
what the score cannot see — a dropped safeguard, a DSPy field name, the reflector's own
constraints block — and `program.GatedInstructionProposer` rejects and re-asks on those
during the search, and the same check refuses a result at selection.

`--dry-run` and the tests need no third-party packages: everything that touches
DSPy lives in `program.py`, which is imported only after the dry-run returns.
"""

from __future__ import annotations

import argparse
import json
import sys
from collections import Counter
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import corpus  # noqa: E402
import dictation_mix  # noqa: E402
import metrics  # noqa: E402
from candidates import (  # noqa: E402
    BASELINE,
    BASELINES,
    CANDIDATES,
    missing_safeguards,
    objections,
)
from progress import Progress  # noqa: E402


def print_table(rows: list[tuple[str, dict[str, float]]], title: str, axis: str) -> None:
    """Every axis, with the selecting one marked so a blended winner stays legible."""
    print(f"\n{title}")
    header = "  ".join(f"{name + ' *' if name == axis else name:>9}" for name in metrics.AXES)
    print(f"  {'candidate':<22} {header}")
    print(f"  {'-' * 22} {'  '.join(['-' * 9] * len(metrics.AXES))}")
    for name, scores in sorted(rows, key=lambda row: row[1][axis], reverse=True):
        print(f"  {name:<22} " + "  ".join(f"{scores[a]:>9.4f}" for a in metrics.AXES))


def print_samples(loaded: corpus.Corpus, count: int) -> None:
    print(f"\nExamples (showing {min(count, len(loaded))} of {len(loaded)})")
    for utterance in loaded.utterances[:count]:
        floor = utterance.scored(utterance.disfluent)
        print(f"\n  input    : {utterance.disfluent}")
        print(f"  target   : {utterance.reference}")
        if utterance.operations:
            print(f"  injected : {', '.join(utterance.operations)}")
        print(f"  uncleaned: content {floor.content:.3f} / format {floor.format:.3f}")


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description=__doc__,
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )

    data = parser.add_argument_group("corpus")
    data.add_argument(
        "--source",
        default=corpus.DEFAULT_SOURCES,
        help=f"which corpus or corpora to score against, comma-separated (default: "
        f"{corpus.DEFAULT_SOURCES}). nyra is hand-annotated Switchboard pairs with casing "
        "repaired — the search's training material. voicearena is the public split of the "
        "Voice Arena dictation benchmark, real dictation with recorded audio; its rows are "
        "reserved for dev and test, so it decides and reports the winner. Registered: "
        f"{', '.join(corpus.SOURCES)}. builtin is a bundled sample made disfluent by the "
        "injector, for the offline path. The standalone dictation mix searches Nyra and "
        "Barali training pairs and uses Barali's separate evaluation files for dev and test",
    )
    data.add_argument(
        "--voicearena-input",
        default="stt",
        choices=("stt", "spoken"),
        help="voicearena's input side (default: stt — the service's own transcript of each "
        "recording, which is what the rewrite receives in the product; needs "
        "ASSEMBLYAI_API_KEY the first time, one transcription per clip, then cached). "
        "spoken uses the dataset's spoken_text, which still has numbers, emails and code "
        "in spoken form the STT would already have written out",
    )
    data.add_argument(
        "--limit",
        type=int,
        default=4000,
        help="how many pairs to load (default: 4000, most of nyra's 4458-row train split). "
        "For dictation this caps each training source separately. For a regular split, "
        "everything past --dev-fraction and "
        "--test-fraction becomes train, and train rows are the free ones: GEPA draws a "
        "fixed number of fixed-size reflection minibatches however large the trainset is, "
        "so raising this buys more varied feedback at no extra model cost. The ceiling is "
        "the corpus (nyra is ~5k utterances) and the datasets-server rate "
        "limit, not the budget — set HF_TOKEN for a large load",
    )
    data.add_argument(
        "--voicearena-in-search",
        type=float,
        nargs="?",
        const=0.5,
        default=0.0,
        metavar="SHARE",
        help="release this share of the held-out Voice Arena rows into the search (default "
        "when given: 0.5), split evenly between GEPA's valset and its reflection set, so it "
        "ranks and learns on dictation instead of only being judged on it. The rest stay in "
        "dev and test. Off by default: every Voice Arena row is held out",
    )
    data.add_argument(
        "--split",
        default=None,
        help="dataset split to read from every source (default: each source's own — "
        "train for nyra, test for voicearena, which publishes nothing else). The harness "
        "makes its own train/dev/test partition of whatever it loads",
    )
    data.add_argument("--jsonl", help="load pairs (or bare references) from a local .jsonl")
    data.add_argument(
        "--reserve-jsonl",
        help="with --source dictation, exclude matches to either side of each local "
        "disfluent/reference pair from all pools. The excluded text is never sent to a model",
    )

    injection = parser.add_argument_group("synthetic injection (reference-only sources)")
    injection.add_argument("--seed", type=int, default=7)
    injection.add_argument(
        "--severity",
        type=float,
        default=0.35,
        help="0..1; scales how often a disfluency is injected (default: 0.35)",
    )
    injection.add_argument(
        "--strip-formatting",
        action="store_true",
        help="also lowercase and unpunctuate, making formatting restoration part of the task",
    )

    evaluation = parser.add_argument_group("evaluation")
    evaluation.add_argument(
        "--metric",
        default="blend",
        choices=metrics.AXES,
        help="which axis selects the winner (default: blend, 0.7 content / 0.3 format)",
    )
    evaluation.add_argument(
        "--dev-fraction",
        type=float,
        default=900,
        metavar="ROWS_OR_FRACTION",
        help="dev rows, absolute at 1 or above and a fraction below (default: 900). Dev "
        "decides which instruction ships — baseline versus the optimizer's result — and "
        "the optimizer never sees it: its own valset is carved from train instead "
        "(--gepa-valset). Sized for resolution: a search once won by +0.008 on 50 valset "
        "rows and lost by 0.006 on 150 dev rows, both inside the noise, so the binding "
        "constraint on finding a winner is how finely the difference can be measured. Tripled "
        "from 300 after a --auto heavy search came in 0.001 behind its seed — a verdict that "
        "cost 27 reflection trials and could not be trusted either way",
    )
    evaluation.add_argument(
        "--gepa-valset",
        type=float,
        default=450,
        metavar="ROWS_OR_FRACTION",
        help="rows taken off train for the optimizer's own valset (default: 450). GEPA "
        "scores every surviving candidate against all of it, so its size multiplies the "
        "search's cost while buying no exploration — that depends only on --auto. GEPA's "
        "own advice is the smallest set that still matches the task distribution, and 50 "
        "was that; it was raised to 150 because at 50 the Pareto front was ranking candidates "
        "on differences it could not resolve, and picking a winner that dev then rejected, and "
        "tripled again alongside dev. Noise falls as the square root, so 3x the rows is ~42% "
        "less of it — nothing cheaper buys that",
    )
    evaluation.add_argument(
        "--test-fraction",
        type=float,
        default=450,
        metavar="ROWS_OR_FRACTION",
        help="held-out rows, absolute at 1 or above and a fraction below (default: 450). "
        "Scored twice at the end, for the winner and the baseline; no selection step sees "
        "it, so this is the honest number",
    )
    evaluation.add_argument(
        "--num-threads",
        type=int,
        default=1,
        help="concurrent model calls (default: 1). Serial by default because the LLM "
        "Gateway rate-limits, and a 429 storm mid-run costs more wall-clock than the "
        "concurrency saves; raise it for a provider that tolerates the parallelism",
    )
    evaluation.add_argument(
        "--dry-run",
        action="store_true",
        help="build and score the corpus without calling any model",
    )
    evaluation.add_argument(
        "--reflection-minibatch-size",
        type=int,
        default=8,
        help="scored examples the reflector sees before rewriting the instruction "
        "(default: 8). GEPA's own default is 3, which on a task this well-solved is "
        "often three near-perfect examples and almost no failure to generalise from. "
        "Cheap next to the periodic full-valset evals",
    )
    evaluation.add_argument(
        "--candidates",
        default=None,
        choices=("baseline", "all"),
        help="which candidates to score on dev before searching. Default: baseline only "
        "for a search run (it is the bar, the fallback, and the seed — the rest cost "
        "len(CANDIDATES) x dev calls to re-rank instructions the search will not use), "
        "and all of them under --optimizer none, where the ranking is the whole point",
    )
    evaluation.add_argument("--show-samples", type=int, default=3)

    model = parser.add_argument_group("model")
    model.add_argument(
        "--model",
        default="openai/qwen3.5-4b-32k-fast",
        help="LiteLLM model id standing in for the service's rewrite model. Defaults to a "
        "small model behind the AssemblyAI LLM Gateway because the service's own rewrite "
        "runs under a ~5s budget and is probably small too — an instruction tuned against "
        "a frontier model can rely on comprehension the real one lacks. `openai/` selects "
        "the wire protocol, not the vendor: the gateway is OpenAI-compatible, so this "
        "reads OPENAI_API_KEY (set it to your AssemblyAI key)",
    )
    model.add_argument(
        "--reflection-model",
        default="openai/claude-opus-4-8",
        help="model that rewrites instructions during --optimizer gepa. Deliberately NOT "
        "the default --model: a 4B model writing its own instructions is the weakest link "
        "in the loop. The `openai/` prefix is LiteLLM routing and is stripped before the "
        "gateway sees it, so the id it receives is the bare one. Pass the same id as "
        "--model to collapse them",
    )
    model.add_argument(
        "--api-base",
        default="https://llm-gateway.assemblyai.com/v1",
        help="API base URL for both --model and --reflection-model (default: the "
        "AssemblyAI LLM Gateway). Pass an empty string to use the provider's own endpoint, "
        "e.g. with --model anthropic/claude-opus-5",
    )
    model.add_argument(
        "--max-tokens",
        type=int,
        default=8192,
        help="output ceiling for the task model (default: 8192). A cleaned transcript is a "
        "sentence or two, so this is not sized for the answer — it is headroom for reasoning "
        "tokens, which count against the same budget. Truncation here is silently corrupting "
        "rather than loud: see ModelSpec.max_tokens",
    )
    model.add_argument(
        "--temperature",
        type=float,
        default=None,
        help="sampling temperature for the task model only (default: unset, provider "
        "decides). Reach for it when the task model truncates at --max-tokens: a cleaned "
        "transcript is a sentence or two, so hitting the ceiling means a repetition loop, "
        "and the loop gets scored as the cleanup. Not applied to the reflection model, "
        "which is normally a Claude one and rejects an explicit temperature",
    )
    model.add_argument(
        "--reflection-max-tokens",
        type=int,
        default=65536,
        help="output ceiling for the reflection model (default: 65536). Much larger than "
        "--max-tokens because this model thinks at length before writing an instruction, and "
        "extended thinking counts against the same budget. Kept separate so a frontier "
        "reflector's headroom is not demanded of a small task model on a 32k context",
    )
    search = parser.add_argument_group("search")
    search.add_argument(
        "--optimizer",
        default="gepa",
        choices=("none", "gepa"),
        help="gepa (default) evolves a new instruction from --start; none only ranks the "
        "built-in candidates, which is the cheap way to sanity-check a corpus or a model "
        "before paying for a search",
    )
    search.add_argument(
        "--auto",
        default="heavy",
        choices=("light", "medium", "heavy"),
        help="optimizer search budget (default: heavy). This is the knob that decides how "
        "many ideas get tried — 10 reflection trials at light, 18 at medium, 27 at heavy, "
        "independent of corpus size. Shrinking --gepa-valset makes each trial cheaper; "
        "only this makes there be more of them",
    )
    search.add_argument(
        "--baseline",
        default=BASELINE,
        choices=BASELINES,
        help="the shipped instruction a run must beat, falls back to, and (under the default "
        "--start) evolves from: prior-winner (default) is Fast's, smart-winner is Smart's. "
        "Match it to --model — a Smart search against Fast's instruction aims at the wrong bar",
    )
    search.add_argument(
        "--seed-file",
        default=None,
        metavar="PATH",
        help="start the search from the instruction in this file instead of --start (e.g. a "
        "previous run's winner). It must state the safeguards like any candidate, and is "
        "scored on dev next to BASELINE",
    )
    search.add_argument(
        "--start",
        default="prior-winner",
        choices=("prior-winner", "best-candidate"),
        help="which instruction the optimizer starts from (default: prior-winner, the "
        "evolved instruction in candidates.py, the strongest we have; best-candidate "
        "starts from whichever "
        "hand-written candidate topped dev instead)",
    )

    live_group = parser.add_argument_group("live verification (macOS, real endpoint)")
    live_group.add_argument(
        "--verify-live",
        type=int,
        default=0,
        metavar="N",
        help="after picking a winner, run N held-out utterances through the REAL dictation "
        "API — as audio, then POSTed with the winner as "
        "config.llm_instruction. The only measurement here that uses the rewrite model "
        "the instruction actually ships to; everything else scores a stand-in. Needs "
        "ASSEMBLYAI_API_KEY and a Mac. Rows that carry a recording (voicearena) are "
        "played as recorded rather than synthesized, and come first. 0 disables",
    )
    live_group.add_argument(
        "--rewrite-mode",
        default="fast",
        choices=("fast", "smart"),
        help="which rewrite model --verify-live asks for, as the app's Fast/Smart setting "
        "does (default: fast, which omits rewrite_mode; smart sends rewrite_mode: smart)",
    )
    live_group.add_argument(
        "--verify-baseline",
        action="store_true",
        help="also run the same audio with no instruction, which selects the service's "
        "own default wording — what Blurt sent before it began sending an instruction. This "
        "is the comparison the text harness cannot make: guessed-default only ever guessed "
        "at that wording, and this uses the wording itself",
    )

    parser.add_argument("--out", default=None, help="write the full results as JSON to this path")
    args = parser.parse_args(argv)
    if args.limit < 0 or min(args.dev_fraction, args.test_fraction, args.gepa_valset) < 0:
        parser.error("sizes and fractions must be non-negative")
    if args.source == "dictation":
        if args.jsonl or args.split or args.voicearena_in_search:
            parser.error(
                "--source dictation uses fixed splits and cannot be combined with "
                "--jsonl, --split or --voicearena-in-search"
            )
        if min(args.limit, args.dev_fraction, args.test_fraction) <= 0:
            parser.error("dictation needs positive training, dev and test sizes")
    elif args.reserve_jsonl:
        parser.error("--reserve-jsonl requires --source dictation")
    return args


def describe_length(instruction: str) -> str:
    """`1529 chars` — informational only; neither the API nor the app caps the field."""
    return f"{len(instruction)} chars"


#: The `CANDIDATES` key a `--seed-file` instruction is registered under.
SEED_FILE = "seed-file"


def load_seed_file(path: str | None) -> None:
    """Register `--seed-file`'s instruction as a candidate, refusing an unshippable one.

    Held to the same gate as a proposal (`objections`): a seed missing a safeguard would
    hand the search an instruction it could never select, and one carrying the
    constraints block would ship scaffolding. Field names are checked by the proposer
    once DSPy is loaded; this runs before, so the dry-run path stays DSPy-free.
    """
    if not path:
        return
    text = Path(path).read_text(encoding="utf-8").strip()
    if not text:
        raise SystemExit(f"--seed-file {path} is empty")
    if problems := objections(text, fields=()):
        listed = "\n".join(f"  - {note.message}" for note in problems)
        raise SystemExit(f"--seed-file {path} could not be shipped as written:\n{listed}")
    CANDIDATES[SEED_FILE] = text


def check_candidates() -> None:
    """Refuse to start if a hand-written candidate could never be shipped.

    Before any model call, because these are typo-class mistakes and paying for a full
    sweep to discover one is pure waste: if a later edit strips a safeguard from
    `BASELINE`, this is what says so.

    Only `BASELINE` is held to the safeguard requirement. The other candidates are
    deliberately terse one-liners whose job is to be *contrast* — `guessed-default` is
    a floor, not something anyone would ship — and demanding the full safeguard set of
    them would turn the comparison set into six copies of the same careful paragraph.
    """
    problems: list[str] = []
    for name, text in CANDIDATES.items():
        if name in BASELINES and (absent := missing_safeguards(text)):
            stems = ", ".join(stem for stem, _ in absent)
            problems.append(f"  {name}: a shipped instruction is missing safeguard(s): {stems}")
    if problems:
        raise SystemExit(
            "These candidates.py instructions could not be shipped as written:\n"
            + "\n".join(problems)
        )


def resolve_candidates(args: argparse.Namespace) -> list[str]:
    """Which candidates get scored on dev before the search.

    Sweeping all of them costs `len(CANDIDATES) × dev` calls to re-establish an
    ordering that mostly does not change, so a search run scores only what it needs:
    `BASELINE`, which is simultaneously the bar the optimized instruction must clear,
    the fallback if it doesn't, and — under the default `--start` — the seed. Its
    score against the no-cleanup floor is also the setup check the full sweep used to
    provide: an instruction this strong landing near the floor means the model or the
    corpus is wrong, not the instruction.

    A run that isn't searching gets the full table, because ranking one candidate is
    not a ranking. That is the shape of `--optimizer none`: the cheap pass you make
    when you have changed the corpus or the model and want the ordering itself.
    """
    if (
        args.candidates == "all"
        or (args.candidates is None and args.optimizer == "none")
        # Nothing has been scored yet, so "best" is unknowable without the sweep.
        or args.start == "best-candidate"
    ):
        return list(CANDIDATES)
    # A seed file is the seed, so it is scored too: the search's result is compared
    # against the instruction it started from.
    baseline = getattr(args, "baseline", BASELINE)
    return [baseline, SEED_FILE] if SEED_FILE in CANDIDATES else [baseline]


def run_live_verification(
    args: argparse.Namespace,
    winner_name: str,
    winner_instruction: str,
    test: list[corpus.Utterance],
) -> dict[str, dict[str, float]] | None:
    """Score the winner on the rewrite model it will actually ship to.

    Held-out rows on purpose: this is a check on the result, not another selection
    step, and running it on data the search saw would only re-report the search.

    Deferred import and a caught `Unavailable` because this is the one part of the
    harness that needs a Mac, a network and a key. A run that has already paid for a
    search should report what it found rather than exit on a missing `say`.
    """
    if not args.verify_live:
        return None

    import os  # noqa: PLC0415 — only this path needs the environment

    import live  # noqa: PLC0415 — subprocess + urllib, unused by every other path

    api_key = os.environ.get("ASSEMBLYAI_API_KEY")
    if not api_key:
        print("\nSkipping --verify-live: ASSEMBLYAI_API_KEY is not set.")
        return None

    sample = test[: args.verify_live]
    runs: list[tuple[str, str | None]] = [(winner_name, winner_instruction)]
    if args.verify_baseline:
        # `None` omits the instruction — the service's own default wording, which no
        # text-only candidate can stand in for.
        runs.append(("service default (no instruction)", None))

    rewrite_mode = None if args.rewrite_mode == "fast" else args.rewrite_mode
    summaries: dict[str, dict[str, float]] = {}
    try:
        # Prepared once and replayed, so both runs hear byte-identical audio and the
        # download/`say`/`afconvert` work is not repeated per candidate.
        spoken = live.synthesize_all(sample)
        with Progress(len(runs) * len(sample), "Verifying against the real endpoint") as meter:
            for name, instruction in runs:
                results = live.verify(
                    spoken,
                    instruction,
                    api_key,
                    on_example=lambda n=name: meter.tick(n),
                    rewrite_mode=rewrite_mode,
                )
                summaries[name] = live.summarize(results)
    except Exception as error:  # noqa: BLE001 — see below
        # Any failure here, not only `Unavailable`: this runs after hours of paid search,
        # and an uncaught error from it (once, an expired audio URL's 403) killed the run
        # before `--out` was written. The search's result outranks the live check.
        print(f"\nSkipping --verify-live: {type(error).__name__}: {error}")
        return None

    recordings = sum(bool(u.audio_url) for u in sample)
    print(
        f"\nReal endpoint ({args.rewrite_mode}), {len(sample)} held-out utterances: "
        f"{recordings} recorded, {len(sample) - recordings} synthesized with `say`"
    )
    print(f"  {'instruction':<30} {'no-rewrite':>11} {'delivered':>11} {'gain':>8} {'llm_err':>8}")
    print(f"  {'-' * 30} {'-' * 11} {'-' * 11} {'-' * 8} {'-' * 8}")
    for name, summary in summaries.items():
        print(
            f"  {name:<30} {summary['floor_content']:>11.4f} {summary['content']:>11.4f} "
            f"{summary['gain']:>+8.4f} {summary['llm_error_rate']:>8.0%}"
        )
    if recordings < len(sample):
        print(
            "  Synthesized speech is not dictated speech and the STT pass adds its own "
            "errors,\n  so read the ranking, not the absolute scores. Same audio for every row."
        )
    return summaries


def resolve_axis(requested: str, loaded: corpus.Corpus) -> str:
    """Refuse to select on an axis the corpus cannot measure.

    Some corpora carry casing or punctuation their targets did not intend — most
    often because the clean side was produced by mechanically deleting spans, which
    strands the following word in lowercase. Scoring formatting against that
    penalizes a *correct* cleanup, so `blend` degrades to `content` with a note and
    an explicit `--metric format` is an error rather than a meaningless number.
    """
    if loaded.formatting_is_measurable or requested == "content":
        return requested
    if requested == "format":
        raise SystemExit(
            f"--metric format needs a corpus with trustworthy target formatting; "
            f"{loaded.source} does not have it. Use --source nyra for repaired casing, or "
            "--source builtin --strip-formatting to pose formatting restoration as a task."
        )
    print(
        f"\nNote: {loaded.source} targets carry formatting artifacts from mechanical "
        "cleanup, so the formatting axis would penalize a correct answer — selecting on content."
    )
    return "content"


def load_splits(args: argparse.Namespace):
    if args.source == "dictation":
        return dictation_mix.load(
            limit=args.limit,
            seed=args.seed,
            dev_size=args.dev_fraction,
            test_size=args.test_fraction,
            reserve_jsonl=args.reserve_jsonl,
        )
    loaded = corpus.load(
        source=args.source,
        limit=args.limit,
        split=args.split,
        jsonl=args.jsonl,
        seed=args.seed,
        severity=args.severity,
        strip_formatting=args.strip_formatting,
        voicearena_input=args.voicearena_input,
    )
    train, dev, test = corpus.split(
        list(loaded.utterances),
        args.seed,
        args.dev_fraction,
        args.test_fraction,
        search_share=args.voicearena_in_search,
    )
    return loaded, train, dev, test


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    check_candidates()
    load_seed_file(args.seed_file)
    loaded, train, dev, test = load_splits(args)
    print(f"Loaded {len(loaded)} pairs from {loaded.source}: {loaded.detail}")
    print(f"{loaded.disfluent_fraction:.0%} of pairs differ from their target")
    if unused := len(loaded) - len(train) - len(dev) - len(test):
        print(f"Left {unused} surplus held-out rows out of the search.")
    # The optimizer's valset comes off train, not out of dev. Three sets, three jobs:
    # the search tracks candidates against `validation`, dev decides which instruction
    # ships, and test is the number reported. Carving the valset from dev instead —
    # which is what this did until the sets were separated — leaves the set that
    # steered the search also judging it, and a search that overfits 50 rows then
    # reports its overfitting as a win.
    validation, train = corpus.carve_validation(train, args.gepa_valset)
    print(
        f"Split: {len(train)} train / {len(validation)} optimizer valset / "
        f"{len(dev)} dev / {len(test)} test"
    )
    if len({u.source for u in loaded.utterances}) > 1:
        slices = (("train", train), ("valset", validation), ("dev", dev), ("test", test))
        for name, rows in slices:
            mix = Counter(u.source for u in rows)
            print(f"  {name:<6} " + ", ".join(f"{k} {v}" for k, v in sorted(mix.items())))

    if not dev or not test:
        raise SystemExit(
            "Dev and test each need at least one pair. Load more pairs or adjust "
            "--dev-fraction and --test-fraction."
        )

    if args.show_samples:
        print_samples(loaded, args.show_samples)

    axis = resolve_axis(args.metric, loaded)
    floors = {"dev": corpus.no_cleanup_floor(dev), "test": corpus.no_cleanup_floor(test)}
    print(
        f"\nNo-cleanup floor ({axis}) — the corpus's disfluent side scored against its "
        f"own target, no model involved: dev {floors['dev'][axis]:.4f}, "
        f"test {floors['test'][axis]:.4f}"
    )
    print(
        f"A false start left uncorrected costs {metrics.FALSE_START_WEIGHT:g} errors per word "
        f"rather than one; {corpus.false_start_fraction(dev):.0%} of dev rows and "
        f"{corpus.false_start_fraction(test):.0%} of test rows contain one"
    )

    if args.dry_run:
        print("\n--dry-run: corpus and scoring verified; no model was called.")
        return 0

    if args.optimizer != "none" and not train:
        raise SystemExit("No training pairs left. Reduce the split sizes or use --optimizer none.")

    import program  # noqa: PLC0415 — deferred so the dry-run path never imports DSPy

    spec = program.ModelSpec(
        model=args.model,
        api_base=args.api_base,
        max_tokens=args.max_tokens,
        reflection_max_tokens=args.reflection_max_tokens,
        temperature=args.temperature,
    )
    program.configure(spec)

    scoring = resolve_candidates(args)
    dev_rows: list[tuple[str, dict[str, float]]] = []
    with Progress(len(scoring) * len(dev), "Scoring candidates on dev") as meter:
        for index, name in enumerate(scoring, start=1):
            note = f"{name} ({index}/{len(scoring)})"
            scores = program.evaluate(
                program.build(CANDIDATES[name]),
                dev,
                args.num_threads,
                on_example=lambda n=note: meter.tick(n),
            )
            dev_rows.append((name, scores))
    print_table(dev_rows, f"Candidate instructions on dev, selecting on {axis}", axis)

    winner_name, winner_scores = max(dev_rows, key=lambda row: row[1][axis])
    winner_instruction = CANDIDATES[winner_name]

    if args.optimizer != "none":
        # The seed is an ordinary candidate, scored in the sweep above, and may
        # legitimately win. Nothing to score separately.
        if args.seed_file:
            seed_name = SEED_FILE
        else:
            seed_name = args.baseline if args.start == "prior-winner" else winner_name
        seed_instruction = CANDIDATES[seed_name]
        seed_scores = dict(dev_rows)[seed_name]

        proposer = program.GatedInstructionProposer()

        print(f"\nRunning {args.optimizer} from {seed_name} ({describe_length(seed_instruction)})…")
        optimized = program.optimize(
            program.build(seed_instruction),
            axis=axis,
            spec=spec,
            reflection_model=args.reflection_model,
            train=train,
            validation=validation,
            auto=args.auto,
            num_threads=args.num_threads,
            proposer=proposer,
            reflection_minibatch_size=args.reflection_minibatch_size,
        )
        optimized_instruction = optimized.signature.instructions
        if proposer.rejected:
            # A search that spent itself fighting the gate should be visible, not
            # inferred from a disappointing score.
            print(
                f"\nThe proposer rejected {proposer.rejected} unshippable proposal(s); "
                f"{proposer.abandoned} were abandoned and left unchanged after the retries. "
                "A high abandoned count means the search spent its iterations re-scoring the "
                "instruction it started from."
            )
        with Progress(len(dev), "Re-scoring the optimized instruction") as meter:
            optimized_scores = program.evaluate(
                optimized, dev, args.num_threads, on_example=meter.tick
            )
        optimized_name = f"{args.optimizer}-optimized"
        dev_rows.append((optimized_name, optimized_scores))
        print_table(dev_rows, f"With the optimized instruction, on dev ({axis})", axis)
        print(f"\nThe optimized instruction is {describe_length(optimized_instruction)}.")
        delta = optimized_scores[axis] - seed_scores[axis]
        print(
            f"Against {seed_name}, the instruction it started from: {delta:+.4f} on {axis} "
            f"({seed_scores[axis]:.4f} → {optimized_scores[axis]:.4f})."
        )

        # The shippability gate comes before the score comparison, because a better
        # score on an instruction that cannot ship is not a better instruction. The
        # same `objections` the proposer re-asks on, applied once more at the end:
        # under GEPA they should already be satisfied, but the proposer gives up after
        # its retries and MIPROv2 has no proposal hook at all, so this is the guarantee.
        # The proposer's own fields, so the in-search gate and this one cannot disagree.
        final_objections = objections(optimized_instruction, proposer.fields)
        if final_objections:
            listed = "\n".join(f"  - {note.message}" for note in final_objections)
            print(
                f"\nRefusing to select it. Keeping {winner_name}.\n{listed}\n"
                "The search is stochastic, so re-running is worth a try; --auto heavy buys "
                "more of it."
            )
        elif optimized_scores[axis] > winner_scores[axis]:
            winner_name = optimized_name
            winner_instruction = optimized_instruction
        else:
            print(
                f"\n{args.optimizer} did not beat {winner_name} on dev; keeping the hand-written one."
            )

    # Held-out test scores for the winner and for the shipped-default proxy, so the
    # reported improvement is measured on data no selection decision saw.
    scored_on_test = [(winner_name, winner_instruction)]
    if winner_name != args.baseline:
        scored_on_test.append((args.baseline, CANDIDATES[args.baseline]))
    test_rows = []
    with Progress(len(scored_on_test) * len(test), "Scoring on held-out test") as meter:
        for name, instruction in scored_on_test:
            test_rows.append(
                (
                    name,
                    program.evaluate(
                        program.build(instruction),
                        test,
                        args.num_threads,
                        on_example=lambda n=name: meter.tick(n),
                    ),
                )
            )
    print_table(test_rows, f"Held-out test ({axis})", axis)

    live_summary = run_live_verification(args, winner_name, winner_instruction, test)

    print(f"\nBest cleanup instruction on dev ({describe_length(winner_instruction)}):\n")
    print(f"  {winner_instruction}\n")
    print(
        f"Compare this exact instruction with {args.baseline} on the same recordings before "
        "changing the app. A higher text score can still mean more drafts need edits."
    )

    if args.out:
        results = {
            "config": vars(args),
            "selected_axis": axis,
            "corpus": {
                "source": loaded.source,
                "detail": loaded.detail,
                "count": len(loaded),
                "disfluent_fraction": loaded.disfluent_fraction,
                "formatting_is_measurable": loaded.formatting_is_measurable,
            },
            "split": {
                "train": len(train),
                "optimizer_validation": len(validation),
                "dev": len(dev),
                "test": len(test),
            },
            "no_cleanup_floor": floors,
            "dev": dict(dev_rows),
            "test": dict(test_rows),
            "winner": {
                "name": winner_name,
                "instruction": winner_instruction,
                "length": len(winner_instruction),
            },
            "live": live_summary,
            "candidates": CANDIDATES,
        }
        Path(args.out).write_text(json.dumps(results, indent=2) + "\n", encoding="utf-8")
        print(f"\nWrote {args.out}")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
