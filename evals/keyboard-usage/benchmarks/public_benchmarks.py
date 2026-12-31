"""Score the keyboard engine on public keyboard benchmarks, beside the systems they publish.

Usage:
  public_benchmarks.py make       download the sets; write public.json for training/piece_bench.py
  public_benchmarks.py score TAG  score the replay logs TAG.<split>.log

Both read and write the working folder ($BLURT_KEYBOARD_WORK). The splits are `t37k`
(typing37k-clean, one fixed fifth of its sentences), `msfix` and `mscomplete`
(the makes-sense keyboard benchmark). README.md says what each measures.
"""

import argparse
import difflib
import hashlib
import json
import math
import os
import re
import sys
import tempfile
import urllib.request
from collections.abc import Iterable
from pathlib import Path

WORK = Path(os.environ.get("BLURT_KEYBOARD_WORK", Path.home() / "blurt-keyboard-training-work"))
HUB = "https://huggingface.co/datasets/{repo}/resolve/{revision}/{path}"
T37K = ("MostLime/typing37k-clean", "a3ab7394d850a70e7951bf0fafb81b75095e4de9")
MAKES_SENSE = ("makes-sense/keyboard-eval", "bdf389722f90dd050af58f460a3778610b5e45b5")
FIX = ("fix-oasst2", "fix-commits", "fix-real")
COMPLETE = ("complete-oasst2", "complete-commits")
SEEDS = (1, 2, 3)
# The published answers scored beside ours: macOS's own keyboard, the 36 KB model, its 5B teacher.
PUBLISHED = {
    "macos": "macOS built-in",
    "keyboard": "makes-sense 36 KB",
    "grpo2": "makes-sense teacher (5B)",
}
WORD = re.compile(r"[^\W\d_]+(?:['’][^\W\d_]+)*")
WRONG_SUGGESTION = 2.0  # keystrokes a wrong suggestion costs, the benchmark's default
SLIP_RATE = 1 / 50  # words typed with a slip, the benchmark's default


def fetch(source: tuple[str, str], path: str) -> Path:
    repo, revision = source
    dest = WORK / "public" / repo.split("/")[1] / path
    if not dest.exists():
        dest.parent.mkdir(parents=True, exist_ok=True)
        # A valid-looking JSONL prefix after a failed transfer is not a cache hit.
        # Keep in-progress data beside the destination and publish only on success.
        with tempfile.TemporaryDirectory(dir=dest.parent, prefix=".download-") as directory:
            pending = Path(directory) / dest.name
            urllib.request.urlretrieve(HUB.format(repo=repo, revision=revision, path=path), pending)  # noqa: S310
            pending.replace(dest)
    return dest


def rows(path: Path) -> list[dict]:
    return [json.loads(line) for line in path.open()]


def fold(sentence: int) -> str:
    """A fixed train/dev/test fold for a typing37k sentence; only test is replayed."""
    point = int.from_bytes(hashlib.sha256(f"prompt/{sentence}".encode()).digest()[:4], "big") % 100
    return "train" if point < 60 else "dev" if point < 80 else "test"


def held_out() -> list[dict]:
    path = fetch(T37K, "data/typing37k_clean.jsonl")
    return [r for r in rows(path) if r["status"] != "removed" and fold(r["sentence_id"]) == "test"]


def replayable(text: str) -> bool:
    """A replay log is one line per item, with `|` between its fields."""
    return "|" not in text and "\n" not in text and "\r" not in text


def items(names: Iterable[str]) -> list[dict]:
    found = (
        row
        for name in names
        for seed in SEEDS
        for row in rows(fetch(MAKES_SENSE, f"data/{name}-seed{seed}.jsonl"))
    )
    return [row for row in found if replayable(row["context"])]


def make() -> None:
    splits = {
        "t37k": sorted({r["typed_text"] for r in held_out() if replayable(r["typed_text"])}),
        # The replay types the closing Space itself.
        "msfix": sorted({row["context"].removesuffix(" ") for row in items(FIX)}),
        "mscomplete": sorted({row["context"] for row in items(COMPLETE)}),
    }
    (WORK / "public.json").write_text(
        json.dumps({k: [{"keys": keys} for keys in v] for k, v in splits.items()})
    )
    for name, keys in splits.items():
        print(name, len(keys))


def replay(tag: str, split: str) -> tuple[dict[str, str], dict[str, list[str]]]:
    """What the engine left in the field after each item, and the bar it showed before the last Space."""
    text: dict[str, str] = {}
    bar: dict[str, list[str]] = {}
    path = WORK / f"{tag}.{split}.log"
    if not path.exists():
        print(f"{split}: no {path.name}, so it is not scored")
        return text, bar
    incomplete = 0
    for raw in path.open(errors="ignore"):
        line = raw.lstrip("\u200b").rstrip("\r\n")
        if line.startswith(f"PHRASE|{split}|Engine|"):
            fields = line.split("|")
            # piece_bench emits one field per literal Space, including the
            # final Space it appends to the input. A cut at a delimiter
            # must not turn an intermediate field into the final result.
            if len(fields) < 6 or len(fields) != 6 + fields[3].count(" ") or fields[-1] != "":
                incomplete += 1
                continue
            text[fields[3]] = fields[-2]
        elif line.startswith(f"CHOICES|{split}|"):
            fields = line.split("|")
            if len(fields) != 5 or fields[-1] != "":
                incomplete += 1
                continue
            bar[fields[2]] = [choice for choice in fields[3].split("\t") if choice]
    if incomplete:
        print(f"{split}: skipped {incomplete} incomplete replay record(s)")
    return text, bar


def plain(word: str) -> str:
    return word.replace("’", "'").lower()


def slots(typed: list[str], out: list[str]) -> list[str]:
    """The output word standing in each typed word's place; a word with no partner counts as wrong."""
    if len(out) == len(typed):
        return out
    aligned = [""] * len(typed)
    for tag, a0, a1, b0, b1 in difflib.SequenceMatcher(
        None, typed, out, autojunk=False
    ).get_opcodes():
        if tag == "equal" or (tag == "replace" and a1 - a0 == b1 - b0):
            aligned[a0:a1] = out[b0:b1]
    return aligned


def wilson_ci(hits: int, total: int, z: float = 1.959963984540054) -> tuple[float, float]:
    """95% Wilson score confidence interval (as percentages in [0, 100])."""
    if total <= 0:
        return (0.0, 0.0)
    p = hits / total
    z2 = z * z
    denom = 1.0 + z2 / total
    center = (p + z2 / (2.0 * total)) / denom
    half = z * math.sqrt((p * (1.0 - p) + z2 / (4.0 * total)) / total) / denom
    return (100.0 * max(0.0, center - half), 100.0 * min(1.0, center + half))


def edit_distance(a: str, b: str) -> int:
    """Optimal string alignment (Damerau-Levenshtein) distance between two words."""
    m = len(b)
    prev2: list[int] = []
    prev = list(range(m + 1))
    for i, ca in enumerate(a, start=1):
        cur = [i] + [0] * m
        for j, cb in enumerate(b, start=1):
            cost = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + int(ca != cb))
            if i > 1 and j > 1 and ca == b[j - 2] and a[i - 2] == cb:
                cost = min(cost, prev2[j - 2] + 1)
            cur[j] = cost
        prev2, prev = prev, cur
    return prev[m]


def bump_slice(
    buckets: dict[str, dict[str, int]],
    name: str,
    *,
    typos: int = 0,
    fixed: int = 0,
    clean: int = 0,
    changed: int = 0,
) -> None:
    """Accumulate typo/clean counts into a named slice bucket."""
    slot = buckets.setdefault(name, {"typos": 0, "fixed": 0, "clean": 0, "changed": 0})
    slot["typos"] += typos
    slot["fixed"] += fixed
    slot["clean"] += clean
    slot["changed"] += changed


def t37k_slices(tag: str, *, fold_name: str = "test") -> dict[str, dict[str, int]]:
    """Aggregate and stratified typing37k-clean counts for a replay log."""
    text, _ = replay(tag, "t37k")
    if not text:
        return {}
    path = fetch(T37K, "data/typing37k_clean.jsonl")
    selected = [
        r for r in rows(path) if r["status"] != "removed" and fold(r["sentence_id"]) == fold_name
    ]
    return _t37k_slices(text, selected)


def _t37k_slices(text: dict[str, str], selected: list[dict]) -> dict[str, dict[str, int]]:
    buckets: dict[str, dict[str, int]] = {}
    for row in selected:
        if row["typed_text"] not in text:
            continue
        raw_words = row["typed_words"]
        typed = [plain(w) for w in raw_words]
        out = slots(typed, [plain(w) for w in WORD.findall(text[row["typed_text"]])])
        count = row["count"]
        for index, word in enumerate(typed):
            gold = {plain(row["gold_words"][index]), *map(plain, row["gold_alts"][index])}
            length_bucket = "len<=3" if len(word) <= 3 else "len4-6" if len(word) <= 6 else "len>=7"
            mid_cap = index > 0 and raw_words[index][:1].isupper()
            has_apos = "'" in word or any("'" in g for g in gold)
            if word in gold:
                chg = count * (out[index] not in gold)
                for key in ("all", length_bucket):
                    bump_slice(buckets, key, clean=count, changed=chg)
                if mid_cap:
                    bump_slice(buckets, "mid_cap", clean=count, changed=chg)
                if has_apos:
                    bump_slice(buckets, "apos", clean=count, changed=chg)
            else:
                fx = count * (out[index] in gold)
                dist = min(edit_distance(word, g) for g in gold)
                dist_bucket = "edit=1" if dist == 1 else "edit=2" if dist == 2 else "edit>=3"
                for key in ("all", length_bucket, dist_bucket):
                    bump_slice(buckets, key, typos=count, fixed=fx)
                if mid_cap:
                    bump_slice(buckets, "mid_cap", typos=count, fixed=fx)
                if has_apos:
                    bump_slice(buckets, "apos", typos=count, fixed=fx)
    return buckets


def _t37k_totals(text: dict[str, str]) -> tuple[int, int, int, int]:
    """Summary only, without the edit distances needed for detailed slices."""
    typos = fixed = clean = changed = 0
    for row in held_out():
        if row["typed_text"] not in text:
            continue
        typed = [plain(w) for w in row["typed_words"]]
        out = slots(typed, [plain(w) for w in WORD.findall(text[row["typed_text"]])])
        for index, word in enumerate(typed):
            gold = {plain(row["gold_words"][index]), *map(plain, row["gold_alts"][index])}
            if word in gold:
                clean += row["count"]
                changed += row["count"] * (out[index] not in gold)
            else:
                typos += row["count"]
                fixed += row["count"] * (out[index] in gold)
    return typos, fixed, clean, changed


def score_t37k(tag: str, *, detail: bool = False) -> None:
    """typing37k-clean's rule: a typo is fixed when the output is in the slot's gold set."""
    text, _ = replay(tag, "t37k")
    if not text:
        return
    # The detailed pass already counts every scored word in its "all" bucket.
    if detail:
        buckets = _t37k_slices(text, held_out())
        total = buckets.get("all", {})
        typos, fixed = total.get("typos", 0), total.get("fixed", 0)
        clean, changed = total.get("clean", 0), total.get("changed", 0)
    else:
        typos, fixed, clean, changed = _t37k_totals(text)
    fixed_rate = f"{100 * fixed / typos:.2f}%" if typos else "n/a"
    changed_rate = f"{100 * changed / clean:.3f}%" if clean else "n/a"
    print(f"t37k  typos fixed {fixed}/{typos} = {fixed_rate}")
    print(f"t37k  correct words changed {changed}/{clean} = {changed_rate}")
    if detail and (typos or clean):
        lo_t, hi_t = wilson_ci(fixed, typos)
        lo_c, hi_c = wilson_ci(changed, clean)
        print(f"t37k  95% CI: typos [{lo_t:.2f}%, {hi_t:.2f}%]  changed [{lo_c:.3f}%, {hi_c:.3f}%]")
        for name in (
            "edit=1",
            "edit=2",
            "edit>=3",
            "len<=3",
            "len4-6",
            "len>=7",
            "mid_cap",
            "apos",
        ):
            if name not in buckets:
                continue
            b = buckets[name]
            t_str = (
                f"{100 * b['fixed'] / b['typos']:5.2f}% ({b['fixed']}/{b['typos']})"
                if b["typos"]
                else "n/a"
            )
            c_str = (
                f"{100 * b['changed'] / b['clean']:5.3f}% ({b['changed']}/{b['clean']})"
                if b["clean"]
                else "n/a"
            )
            print(f"t37k  [{name:7}]  typos {t_str:20}  changed {c_str}")


def retype(have: str, want: str) -> int:
    """Keystrokes to turn the last word `have`, with its Space typed, into `want`."""
    if have == want:
        return 0
    same = next(
        (i for i, (a, b) in enumerate(zip(have, want, strict=False)) if a != b),
        min(len(have), len(want)),
    )
    return (len(have) - same + 1) + (len(want) - same + 1)


def fix_score(found: list[dict], answer: dict[str, str]) -> tuple[float, float, float]:
    """Keystrokes saved per 100 words, the share of slips repaired, and correct words changed per 10,000."""
    slips = [(row, answer[row["id"]]) for row in found if row["kind"]]
    clean = [(row, answer[row["id"]]) for row in found if not row["kind"]]
    saved = sum(
        retype(row["typed"], row["truth"]) - retype(word, row["truth"]) for row, word in slips
    ) / len(slips)
    lost = sum(retype(word, row["truth"]) for row, word in clean) / len(clean)
    repaired = sum(word == row["truth"] for row, word in slips) / len(slips)
    spoiled = sum(word != row["truth"] for row, word in clean) / len(clean)
    return 100 * (SLIP_RATE * saved - (1 - SLIP_RATE) * lost), 100 * repaired, 10_000 * spoiled


def complete_score(found: list[dict], answer: dict[str, str | None]) -> tuple[float, float, float]:
    """Keystrokes saved per prompt, the share of prompts with a suggestion, and the share of those that were right."""
    shown = [(row, answer[row["id"]] or "") for row in found if answer[row["id"]]]
    right = [suggestion for row, suggestion in shown if row["truth"].startswith(suggestion)]
    saved = sum(len(suggestion) - 1 for suggestion in right) - WRONG_SUGGESTION * (
        len(shown) - len(right)
    )
    return saved / len(found), 100 * len(shown) / len(found), 100 * len(right) / max(1, len(shown))


def published(system: str, name: str) -> dict:
    files = (fetch(MAKES_SENSE, f"predictions/{system}-{name}-seed{seed}.jsonl") for seed in SEEDS)
    return {row["id"]: row["output"] for path in files for row in rows(path)}


def suggestion(context: str, bar: list[str]) -> str | None:
    """The bar's first word that goes on from what is typed, as the characters it would add."""
    prefix = re.search(r"[^\W\d_]+(?:['’][^\W\d_]+)*$", context)
    stem = prefix.group() if prefix else ""
    for choice in bar:
        if len(choice) > len(stem) and choice.lower().startswith(stem.lower()):
            return choice[len(stem) :]
    return None


def score_makes_sense(tag: str) -> None:
    text, _ = replay(tag, "msfix")
    for name in FIX:
        found = [row for row in items([name]) if row["context"].removesuffix(" ") in text]
        if not found:
            continue
        slips = sum(bool(row["kind"]) for row in found)
        if slips in (0, len(found)):
            print(f"{name}: needs both typo and clean cases; partial replay not scored")
            continue
        ours = {
            row["id"]: (text[row["context"].removesuffix(" ")].split() or [""])[-1] for row in found
        }
        for label, answer in [
            ("Blurt", ours),
            *((v, published(k, name)) for k, v in PUBLISHED.items()),
        ]:
            net, repaired, spoiled = fix_score(found, answer)
            print(
                f"{name:16} {label:26} {net:+7.1f} keys/100 words  repaired {repaired:5.1f}%  spoiled {spoiled:6.1f}/10k"
            )
    _, bar = replay(tag, "mscomplete")
    for name in COMPLETE:
        found = [row for row in items([name]) if row["context"] in bar]
        if not found:
            continue
        shown = {row["id"]: suggestion(row["context"], bar[row["context"]]) for row in found}
        for label, answer in [
            ("Blurt", shown),
            *((v, published(k, name)) for k, v in PUBLISHED.items()),
        ]:
            net, coverage, precision = complete_score(found, answer)
            print(
                f"{name:16} {label:26} {net:+7.3f} keys/prompt  shown {coverage:5.1f}%  right {precision:5.1f}%"
            )


def main(argv: list[str]) -> None:
    parser = argparse.ArgumentParser(description="Prepare or score public keyboard benchmarks.")
    subparsers = parser.add_subparsers(dest="command", required=True)
    subparsers.add_parser("make")
    score_parser = subparsers.add_parser("score")
    score_parser.add_argument("tag")
    score_parser.add_argument("--detail", action="store_true")
    args = parser.parse_args(argv)
    if args.command == "make":
        make()
    else:
        score_t37k(args.tag, detail=args.detail)
        score_makes_sense(args.tag)


if __name__ == "__main__":  # pragma: no cover - the command line is one call to main
    main(sys.argv[1:])
