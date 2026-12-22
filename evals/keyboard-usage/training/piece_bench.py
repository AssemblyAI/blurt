"""Replay the public keyboard benchmarks through the keyboard's correction rule in
Python, writing the log lines public_benchmarks.py scores.

  piece_bench.py RUN TAG [--splits t37k msfix mscomplete] [--file public.json] [rule flags]

This is the rule in `KeyboardSuggestions.swift`, flag for flag with its `Rule`. A change
to either belongs in both: the README gives the flags that match the shipped numbers."""

from __future__ import annotations

import argparse
import json
import math
from typing import Any

import numpy as np
import torch

from nextword_model import WORK
from piece_model import KNOWN, LETTERS, START, PieceModel, Pieces, code, suggest

MARKS = " .,!?:;"
BATCH = 4096
REAL = set(
    KNOWN
)  # every word taken to be a real one: the model's list, and with --lexicon the frequent words of the training text


COUNTS: dict[str, int] = {}  # each word's count in the web text, with --lexicon
# Spellings that are another word missing its apostrophe and not a word themselves; with --fixed they are always put right.
CONTRACTIONS = (
    "i'm i've don't doesn't didn't isn't wasn't aren't weren't haven't hasn't hadn't can't won't couldn't wouldn't "
    "shouldn't mustn't you're you've you'll they're they've they'll we've would've could've should've that's what's "
    "there's here's where's who's he's she's ain't y'all o'clock"
)
FIXED: dict[str, str] = {}
ALPHABET = "abcdefghijklmnopqrstuvwxyz'"


def neighbours(word: str) -> set[str]:
    """Every real word one letter edit from this one."""
    cuts = [(word[:i], word[i:]) for i in range(len(word) + 1)]
    found = {a + b[1:] for a, b in cuts if b}
    found |= {a + b[1] + b[0] + b[2:] for a, b in cuts if len(b) > 1}
    found |= {a + c + b[1:] for a, b in cuts if b for c in ALPHABET}
    found |= {a + c + b for a, b in cuts for c in ALPHABET}
    return {w for w in found if w in REAL and w != word and w[:1].isalpha()}


def bare(word: str) -> str:
    return word.replace("'", "")


def edits(a: str, b: str) -> int:
    """Letters to add, drop, change or swap with a neighbour to turn one word into the other."""
    rows = [list(range(len(b) + 1))]
    for i in range(1, len(a) + 1):
        row = [i]
        for j in range(1, len(b) + 1):
            best = min(
                rows[i - 1][j] + 1, row[j - 1] + 1, rows[i - 1][j - 1] + (a[i - 1] != b[j - 1])
            )
            if i > 1 and j > 1 and a[i - 1] == b[j - 2] and a[i - 2] == b[j - 1]:
                best = min(best, rows[i - 2][j - 2] + 1)
            row.append(best)
        rows.append(row)
    return rows[-1][-1]


def plain(word: str) -> str:
    return word.lower().replace("’", "'")


def letters(text: str) -> bool:
    return all(c.isascii() and c.isalpha() or c == "'" for c in text)


class Input:
    """The word at the end of the field, as Input.current reads it in Swift."""

    def __init__(self, field: str):
        tail = len(field)
        while (
            tail > 0
            and len(field) - tail < 25
            and (field[tail - 1].isascii() and field[tail - 1].isalpha() or field[tail - 1] in "'’")
        ):
            tail -= 1
        self.word, prior = field[tail:], field[:tail]
        self.context = prior[-192:]
        self.ok = (
            (bool(self.word) or prior.endswith(" "))
            and len(self.word) <= 24
            and (not prior or prior[-1].isspace() or prior[-1] in '([“"')
            and (not self.word or self.word[0].isalpha())
            and all(c.islower() or c in "'’" for c in self.word[1:])
        )
        last = self.context.rstrip(" ")[-1:]
        self.sentence = last in ("\n", ".", "!", "?") and last != ""
        self.key = plain(self.word)

    def shown(self, word: str) -> str:
        if word == "i" or word.startswith("i'"):
            word = "I" + word[1:]
        word = word.replace("'", "’")
        capital = self.word[0].isupper() if self.word else self.sentence
        return word[:1].upper() + word[1:] if capital else word


def splits(typed: str, parts: int = 3) -> list[list[str]]:
    def whole(word):
        return (len(word) > 1 or word in ("a", "i")) and word in KNOWN

    def readings(rest, left):
        found = [[rest]] if whole(rest) else []
        if left > 1 and len(rest) > 1:
            for cut in range(1, len(rest)):
                if whole(rest[:cut]):
                    tail = rest[cut:]
                    tails = readings(tail, left - 1)
                    if tail[0] in "cvbnm":
                        tails = tails + readings(tail[1:], left - 1)
                    found += [[rest[:cut], *t] for t in tails]
        return found

    return [r for r in readings(typed, parts) if len(r) > 1]


class Engine:
    def __init__(self, run: str):
        self.pieces = Pieces()
        self.model = PieceModel.from_pretrained(WORK / "runs" / run).eval()
        self.model.to("cuda" if torch.cuda.is_available() else "cpu")
        self.length = self.model.config.context

    def read(self, context: str) -> list[int]:
        ids = self.pieces.core.encode(context).ids
        return [START, *ids] if len(ids) < self.length else ids[-self.length :]

    def logits(self, ids, hints, last):
        with torch.no_grad():
            out = self.model(
                torch.from_numpy(ids).to(self.model.device),
                letters=torch.from_numpy(hints).to(self.model.device),
            ).logits
        return out if last is None else out[torch.arange(len(ids)), torch.tensor(last)]

    def suggest(self, contexts, hints, keep=6):
        return suggest(self.model, self.pieces, contexts, hints, keep=keep)

    def score(self, pairs: list[tuple[Any, ...]]) -> list[float]:
        """The log-probability of each run of words after its context, every word typed exactly."""
        jobs = []  # (pair, context, pieces, the letters typed for it)
        for n, (context, words, *hint) in enumerate(pairs):
            seen = list(context)
            for word in words:
                part = self.pieces.core.encode(word).ids
                jobs.append((n, list(seen), part, hint[0] if hint else word))
                seen += part
        total = [0.0] * len(pairs)
        for at in range(0, len(jobs), BATCH):
            batch = jobs[at : at + BATCH]
            ids = np.zeros((len(batch), self.length), dtype=np.int64)
            typed = np.zeros((len(batch), self.length, LETTERS), dtype=np.int64)
            where = []
            for r, (_, context, part, word) in enumerate(batch):
                part = part[: self.length - 1]
                seen = (context + part[:-1])[-self.length :]
                ids[r, : len(seen)] = seen
                first = len(seen) - len(part)
                typed[r, first : len(seen)] = code(word) if letters(word) else 0
                where.append((first, part))
            out = torch.log_softmax(self.logits(ids, typed, None).float(), -1).cpu().numpy()
            for r, (n, _, part, _) in enumerate(batch):
                first, kept = where[r]
                if not part or min(part) <= START or first < 0:
                    total[n] = -math.inf
                else:
                    total[n] += float(sum(out[r, first + k, p] for k, p in enumerate(kept)))
        return total


class Typist:
    """One phrase being typed: the field so far and the last Space commit."""

    def __init__(self, keys: str):
        self.keys, self.at, self.field = keys + " ", 0, ""
        self.trace: list[str] = []
        self.previous: tuple[Input, str] | None = None
        self.choices: list[str] = []

    def advance(self) -> Input | None:
        """Type up to the next mark; the input waiting there, or None when the phrase is done."""
        while self.at < len(self.keys) and self.keys[self.at] not in MARKS:
            self.field += self.keys[self.at]
            self.at += 1
        return Input(self.field) if self.at < len(self.keys) else None


def replay(
    engine: Engine,
    phrases: list[str],
    margin: float,
    show: float,
    sure: float = 0.0,
    lead: float | None = None,
    far: int = 99,
    split: float = 0.0,
    look: int = 0,
    fluent: float = -5.0,
):
    typists = [Typist(keys) for keys in phrases]
    active = list(typists)
    while active:
        waiting = [(t, i) for t in active if (i := t.advance()) is not None]
        ready = [(t, i) for t, i in waiting if i.ok and letters(i.key)]
        before = [engine.read(i.context) for _, i in ready]
        found = engine.suggest(before, [i.key for _, i in ready])
        asks: list[tuple[Any, ...]] = []
        plans: list[dict[str, Any]] = []
        for (typist, current), context, words in zip(ready, before, found, strict=True):
            words = [(s, w) for s, w in words if w in REAL]
            others = [(s, w) for s, w in words if w != current.key]
            plan: dict[str, Any] = {
                "others": others,
                "splits": splits(current.key) if len(current.key) > 1 else [],
                "at": len(asks),
            }
            # A split is judged on how the words read, so the model scores it without the letters.
            asks += [(context, s, "") for s in plan["splits"]]
            plan["plain"] = len(asks)
            asks.append((context, [current.key], "") if current.key else (context, []))
            # A word on no list: real words one edit away join the model's own guesses.
            plan["extra"] = []
            if look and len(current.key) > 2 and current.key not in REAL:
                # The commonest few, so a short run of letters with many neighbours stays cheap.
                plan["extra"] = sorted(
                    neighbours(current.key) - {w for _, w in words},
                    key=lambda w: (-COUNTS.get(w, 0), w),
                )[:look]
            plan["looked"] = len(asks)
            asks += [(context, [w], current.key) for w in plan["extra"]]
            plan["typed"] = len(asks)
            asks.append((context, [current.key]) if current.key else (context, []))
            plan["shifts"], plan["kept"] = [], None
            previous = typist.previous
            if (
                previous
                and current.key
                and current.key not in KNOWN
                and current.word[0].islower()
                and current.context == (previous[0].context + previous[1] + " ")[-192:]
            ):
                first, start = previous[0].key, engine.read(previous[0].context)
                moved = [[first[:-1], first[-1] + current.key]] if len(first) > 1 else []
                if len(current.key) > 1:
                    moved.append([first + current.key[0], current.key[1:]])
                plan["shifts"] = [m for m in moved if all(w in KNOWN for w in m)]
                plan["moved"] = len(asks)
                asks += [(start, m) for m in plan["shifts"]]
                plan["kept"] = len(asks)
                asks.append((start, plain(previous[1]).split()))
            plans.append(plan)
        scores = engine.score(asks)
        final = {id(t): t.keys[t.at] == " " and t.at == len(t.keys) - 1 for t, _ in waiting}
        chosen: dict[int, tuple[str, str] | None] = {}
        for (typist, current), plan in zip(ready, plans, strict=True):
            key, others = current.key, plan["others"]
            others = sorted(
                others + [(scores[plan["looked"] + n], w) for n, w in enumerate(plan["extra"])],
                reverse=True,
            )
            listed = key in REAL
            name = (
                bool(current.word)
                and current.word[0].isupper()
                and bool(current.context)
                and not current.sentence
            )
            near = (
                [
                    (s, w)
                    for s, w in others
                    if edits(key, w) <= (far if len(key) > 4 else min(far, 1))
                ]
                if far < 99
                else others
            )
            readings = [(s, w) for s, w in near[:1]]
            # A missed Space: the words must read fluently, and beat a real word typed whole by a lead.
            least = scores[plan["plain"]] + split if listed else -math.inf
            apart = max(
                (
                    (scores[plan["at"] + n], " ".join(s))
                    for n, s in enumerate(plan["splits"])
                    if scores[plan["at"] + n] >= fluent * len(s) and scores[plan["at"] + n] > least
                ),
                default=None,
            )
            best = max(readings, default=None)
            # The same letters with an apostrophe put in or taken out ("dont", "im") need a smaller lead.
            marked = (
                max(((s, w) for s, w in others if bare(w) == bare(key)), default=None)
                if lead is not None
                else None
            )
            if (
                listed or sure < 0
            ):  # sure < 0: every word, listed or not, must be beaten by the margin
                floor = scores[plan["typed"]] + (margin if listed else -sure)
            else:
                floor = math.log(sure) if sure > 0 else -math.inf
            correction = None
            if name or len(key) < 2:
                pass
            elif key in FIXED:
                correction = current.shown(FIXED[key])
            elif apart:
                correction = current.shown(apart[1])
            elif marked and marked[0] > scores[plan["typed"]] + lead:
                correction = current.shown(marked[1])
            elif best and best[0] > floor:
                correction = current.shown(best[1])
            elif listed and current.shown(key) != current.word and plain(current.shown(key)) == key:
                correction = current.shown(key)
            span = None
            if not name and plan["shifts"] and typist.previous:
                single = floor if listed else (best[0] if best else -math.inf)
                kept = scores[plan["kept"]] + single
                top = max((scores[plan["moved"] + n], m) for n, m in enumerate(plan["shifts"]))
                if top[0] > kept:
                    span = typist.previous[1] + " " + current.word
                    correction = typist.previous[0].shown(
                        " ".join(current.shown(w) if n else w for n, w in enumerate(top[1]))
                    )
            if final[id(typist)]:
                offered = [
                    w
                    for s, w in (others if key else [(s, w) for s, w in others])
                    if math.exp(s) >= show
                ]
                typist.choices = [current.shown(w) for w in offered][:3]
            chosen[id(typist)] = (span or current.word, correction) if correction else None
            if not key:
                chosen[id(typist)] = None
        for typist, current in waiting:
            mark = typist.keys[typist.at]
            pick = chosen.get(id(typist))
            usable = current.ok and letters(current.key) and bool(current.word)
            if pick:
                typist.field = typist.field[: len(typist.field) - len(pick[0])] + pick[1]
            typist.previous = (
                (current, pick[1] if pick else current.word)
                if mark == " " and usable and not (pick and " " in pick[0])
                else None
            )
            typist.field += mark
            typist.at += 1
            if mark == " ":
                typist.trace.append(typist.field)
        active = [t for t in active if t.at < len(t.keys)]
    return typists


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("run")
    parser.add_argument("tag")
    parser.add_argument("--margin", type=float, default=2.0)
    parser.add_argument("--show", type=float, default=0.0)
    parser.add_argument(
        "--sure", type=float, default=0.0, help="least probability for replacing an unlisted word"
    )
    parser.add_argument(
        "--mark", type=float, default=None, help="lead an apostrophe-only change needs"
    )
    parser.add_argument(
        "--lexicon", type=int, default=0, help="also real: words this frequent in the web text"
    )
    parser.add_argument(
        "--far", type=int, default=99, help="most letter edits between a word and its replacement"
    )
    parser.add_argument(
        "--fixed",
        action="store_true",
        help="always put the apostrophe into the listed contractions",
    )
    parser.add_argument(
        "--split",
        type=float,
        default=0.0,
        help="the lead a real word read as several needs, on the model's plain score",
    )
    parser.add_argument(
        "--fluent",
        type=float,
        default=-5.0,
        help="the least plain score a word of a split may average",
    )
    parser.add_argument(
        "--look",
        type=int,
        default=0,
        help="for a word on no list, also try this many real words one edit away",
    )
    parser.add_argument("--splits", nargs="+", default=["t37k", "msfix", "mscomplete"])
    parser.add_argument("--file", default="public.json")
    args = parser.parse_args()
    corpus = json.loads((WORK / args.file).read_text())
    if args.lexicon:
        for line in (WORK / "lexicon.tsv").read_text().splitlines():
            word, pages, _ = line.split("\t")
            COUNTS[word] = int(pages)
            if int(pages) >= args.lexicon:
                REAL.add(word)
    if args.fixed:
        FIXED.update({bare(word): word for word in CONTRACTIONS.split()})
    engine = Engine(args.run)
    for split in args.splits:
        phrases = [row["keys"] for row in corpus[split]]
        done = replay(
            engine,
            phrases,
            args.margin,
            args.show,
            args.sure,
            args.mark,
            args.far,
            args.split,
            args.look,
            args.fluent,
        )
        with (WORK / f"{args.tag}.{split}.log").open("w") as out:
            for typist in done:
                keys = typist.keys[:-1]
                out.write(f"PHRASE|{split}|Engine|{keys}|{'|'.join(typist.trace)}|\n")
                out.write(f"CHOICES|{split}|{keys}|{chr(9).join(typist.choices)}|\n")
        print(split, len(done))
