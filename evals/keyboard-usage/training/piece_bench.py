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


# Real words often typed for one another: each is always tried in the other's place.
CONFUSED = (
    "there their they're|your you're you|its it's|then than|to too two|from form|of off|were where we're|in on|"
    "is it if|if of|and an|the they then|want went|who how|does dose|lose loose|no not now know|our out or|"
    "as at|he the she|me my be|so do to|well we'll will|ill i'll|wed we'd|hell he'll|shell she'll|"
    "quite quiet|thing think|on one|a an|this these those thus|has had his|bit but|week weak|here hear|"
    "for or|was as|that than|them then|with will|have gave|can cab|just must|what that|when then"
)
CONFUSIONS: dict[str, set[str]] = {}
for _group in CONFUSED.split("|"):
    for _word in _group.split():
        CONFUSIONS.setdefault(_word, set()).update(w for w in _group.split() if w != _word)


class Channel:
    """How likely a thumb aiming for one word types another: each key struck near its
    centre, with now and then a letter missed, doubled, added or swapped with its neighbour.
    The candidates for a typed word are the real words within two such slips."""

    ROWS = ("qwertyuiop", "asdfghjkl", "zxcvbnm")
    OFFSETS = (0.0, 0.5, 1.5)
    OMIT, ADD, DOUBLE, SWAP, NO_MARK, STRAY = 0.01, 0.003, 0.006, 0.006, 0.4, 0.01
    # A spelling habit, not a slip: vowels written for one another ("seperate", "wierd").
    VOWEL, VOWELS = 0.0, "aeiou"

    def __init__(
        self,
        sigma: float,
        keep: int,
        twin: float = 0.0,
        near: int = 2,
        ranked: bool = False,
    ):
        self.keep = keep
        # The most slips a long word's candidates may be from it; a short word's are one away.
        self.near = near
        # The keyboard ships its word list in order of use, without the counts.
        order = sorted(COUNTS, key=lambda w: (-COUNTS[w], w)) if ranked else []
        self.ranks = {word: rank for rank, word in enumerate(order)}
        # A letter doubled or a double typed once is a spelling habit more than a slip.
        self.twin = twin
        spots = {
            key: (x + self.OFFSETS[y], 1.4 * y)
            for y, row in enumerate(self.ROWS)
            for x, key in enumerate(row)
        }
        self.emit: dict[tuple[str, str], float] = {}
        for aimed, (ax, ay) in spots.items():
            weights = {
                hit: math.exp(-((ax - hx) ** 2 + (ay - hy) ** 2) / (2 * sigma * sigma))
                for hit, (hx, hy) in spots.items()
            }
            total = sum(weights.values())
            for hit, weight in weights.items():
                self.emit[aimed, hit] = (1 - self.STRAY) * weight / total + self.STRAY / 26
        self.total = math.log(sum(COUNTS.values()) or 1)
        # Every real word, under itself and under each spelling with one letter left out.
        self.index: dict[str, list[str]] = {}
        for word in REAL:
            if word[:1].isalpha():
                for form in {word, *(word[:i] + word[i + 1 :] for i in range(len(word)))}:
                    self.index.setdefault(form, []).append(word)
        self.scores: dict[tuple[str, str], float] = {}
        self.found: dict[str, list[str]] = {}

    def prior(self, word: str) -> float:
        if self.ranks:
            return -math.log(self.ranks.get(word, len(self.ranks)) + 2)
        return math.log(COUNTS.get(word, 0) + 1) - self.total

    def score(self, typed: str, word: str) -> float:
        """The log-probability of these letters from a thumb typing this word."""
        if (typed, word) not in self.scores:
            rows = [[0.0] * (len(typed) + 1) for _ in range(len(word) + 1)]
            rows[0][0] = 1.0
            for i in range(len(word) + 1):
                for j in range(len(typed) + 1):
                    aimed, hit = word[i - 1 : i], typed[j - 1 : j]
                    total = rows[i][j]
                    if i and j:
                        struck = self.emit.get((aimed, hit), float(aimed == hit) or self.STRAY / 26)
                        if aimed != hit and aimed in self.VOWELS and hit in self.VOWELS:
                            struck = max(struck, self.VOWEL)
                        total += rows[i - 1][j - 1] * struck
                        if j > 1 and typed[j - 2] == hit:
                            total += rows[i - 1][j - 2] * max(self.DOUBLE, self.twin) * struck
                        if i > 1 and j > 1 and typed[j - 2] == aimed != hit == word[i - 2]:
                            both = aimed in self.VOWELS and hit in self.VOWELS
                            total += rows[i - 2][j - 2] * max(self.SWAP, self.VOWEL * both)
                    if i:
                        paired = aimed in (word[i - 2 : i - 1], word[i : i + 1])
                        missed = max(self.OMIT, self.twin) if paired else self.OMIT
                        total += rows[i - 1][j] * (self.NO_MARK if aimed == "'" else missed)
                    if j:
                        spelled = self.VOWEL / 5 if hit in self.VOWELS else 0.0
                        total += rows[i][j - 1] * max(self.ADD / 26, spelled)
                    rows[i][j] = total
            self.scores[typed, word] = math.log(rows[-1][-1] or 1e-300)
        return self.scores[typed, word]

    def candidates(self, typed: str) -> list[str]:
        """The real words a thumb most plausibly meant, by the slips alone and how common each is."""
        if typed not in self.found:
            forms = {typed, *(typed[:i] + typed[i + 1 :] for i in range(len(typed)))}
            if len(typed) > 4 and self.near > 1:
                forms |= {f[:i] + f[i + 1 :] for f in list(forms) for i in range(len(f))}
            near = {w for form in forms for w in self.index.get(form, ())} - {typed}
            near = {w for w in near if edits(typed, w) <= (self.near if len(typed) > 4 else 1)}
            ranked = sorted(near, key=lambda w: -(self.score(typed, w) + 0.5 * self.prior(w)))
            self.found[typed] = ranked[: self.keep]
        return self.found[typed]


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


def is_fragment(key: str, best: str, prediction: str) -> bool:
    """Keep short completions tap-only, even when another spelling is a closer edit."""
    return (
        len(key) <= 4
        and "'" not in best
        and (best.startswith(key) or (prediction != key and prediction.startswith(key)))
    )


def alternatives(key: str, correction: str | None, words: list[str]) -> list[str]:
    marked = [w for w in CONFUSIONS.get(key, ()) if "'" in w and bare(w) == key]
    prefixes = (key, plain(correction)) if correction else (key,)
    completions = [w for w in words if w.startswith(prefixes)]
    nearby = [
        w
        for w in words
        if not w.startswith(prefixes) and edits(key, w) <= (1 if len(key) <= 4 else 2)
    ]
    return marked + completions + nearby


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
        fallback = "mps" if torch.backends.mps.is_available() else "cpu"
        self.model.to("cuda" if torch.cuda.is_available() else fallback)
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

    def tidy(self) -> None:
        # Apple's GPU keeps every batch shape's memory otherwise, tens of gigabytes over a replay.
        if self.model.device.type == "mps":
            torch.mps.empty_cache()

    def suggest(self, contexts, hints, keep=6):
        found = suggest(self.model, self.pieces, contexts, hints, keep=keep)
        self.tidy()
        return found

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
            self.tidy()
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
        # The last few words in a row committed by Space: each one's input, what was left in the field, and whether that was a change.
        self.chain: list[tuple[Input, str, bool]] = []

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
    back: float | None = None,
    reach: int = 1,
    short: float | None = None,
    channel: Channel | None = None,
    weight: float = 1.0,
    mix: float = 0.0,
    gate: float = 0.0,
    stranger: float = 0.0,
    lax: float | None = None,
    long: int = 7,
    longer: int = 99,
    cap: bool = False,
    doubt: float | None = None,
    rare: int = 0,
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
                "prediction": words[0][1] if words else "",
                "has_context": len(context) > 1,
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
            # With the channel on, every candidate is scored with and without the letters.
            plan["meant"] = []
            if channel and len(current.key) > 1:
                meant = {w for _, w in words} | set(channel.candidates(current.key))
                meant |= CONFUSIONS.get(current.key, set()) | set(plan["extra"])
                plan["meant"] = sorted(meant - {current.key})
            plan["read"] = len(asks)
            asks += [(context, [w], h) for w in plan["meant"] for h in ("", current.key)]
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
        again: list[tuple[Any, ...]] = []
        looks: list[tuple[Any, ...]] = []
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
            # A letter moved across a Space must still beat the word as typed by the usual lead.
            alone = floor if listed else (best[0] if best else -math.inf)
            if channel and plan["meant"]:
                # The slips and the model's reading of the sentence, weighed together.
                at = plan["read"]
                totals = [
                    (
                        channel.score(key, w)
                        + weight * (mix * scores[at + 2 * n + 1] + (1 - mix) * scores[at + 2 * n]),
                        w,
                    )
                    for n, w in enumerate(plan["meant"])
                    # A reading more slips away than a correction may be is no candidate.
                    if not cap or edits(key, w) <= (far if len(key) > 4 else min(far, 1))
                ] or [(-math.inf, key)]
                stays = channel.score(key, key) + weight * (
                    mix * scores[plan["typed"]] + (1 - mix) * scores[plan["plain"]]
                )
                top = max(totals)
                # A long run of letters on no list, one slip from a real word, is seldom a new word.
                near_miss = (
                    lax is not None
                    and len(key) >= long
                    and edits(key, top[1]) <= (2 if len(key) >= longer else 1)
                )
                # A listed word far rarer than the reading it is one slip from is likelier a misspelling
                # the web text repeats than the word meant.
                trusted = listed and not (
                    doubt is not None
                    and channel.ranks.get(key, 0) >= rare
                    and channel.ranks.get(key, 0) >= doubt * (channel.ranks.get(top[1], 0) + 1)
                )
                need = gate if trusted else (lax if near_miss and lax is not None else stranger)
                best = top if top[0] > stays + need else None
                floor = -math.inf
                if marked:
                    plain_marked = scores[at + 2 * plan["meant"].index(marked[1])]
                    if (
                        not plan["has_context"]
                        or "'" not in marked[1]
                        or plain_marked <= scores[plan["plain"]]
                    ):
                        marked = None
            if current.word == "i":
                correction = "I"
            elif name or len(key) < 2:
                pass
            elif key in FIXED:
                correction = current.shown(FIXED[key])
            elif apart:
                correction = current.shown(apart[1])
            elif marked and marked[0] > scores[plan["typed"]] + lead:
                correction = current.shown(marked[1])
            elif best and best[0] > floor and not is_fragment(key, best[1], plan["prediction"]):
                correction = current.shown(best[1])
            elif listed and current.shown(key) != current.word and plain(current.shown(key)) == key:
                correction = current.shown(key)
            span = None
            if not name and plan["shifts"] and typist.previous:
                kept = scores[plan["kept"]] + alone
                top = max((scores[plan["moved"] + n], m) for n, m in enumerate(plan["shifts"]))
                if top[0] > kept:
                    span = typist.previous[1] + " " + current.word
                    correction = typist.previous[0].shown(
                        " ".join(current.shown(w) if n else w for n, w in enumerate(top[1]))
                    )
            if final[id(typist)]:
                offered = [w for s, w in others if math.exp(s) >= show]
                ranked = [span or current.word] if key else []
                if correction:
                    ranked.append(correction)
                ranked.extend(current.shown(w) for w in alternatives(key, correction, offered))
                typist.choices = list(dict.fromkeys(ranked))[:3]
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
            # Looking back: words before this one, left as typed, are read again now this one is known.
            joins = (
                mark == " "
                and usable
                and not (pick and " " in pick[0])
                and (
                    not typist.chain
                    or current.context
                    == (typist.chain[-1][0].context + typist.chain[-1][1] + " ")[-192:]
                )
            )
            entry = (current, pick[1] if pick else current.word, bool(pick))
            typist.chain = [*typist.chain, entry][-reach - 1 :] if joins else []
            if back is None or len(typist.chain) < 2:
                continue
            for spot, (prior, word, mended) in enumerate(typist.chain[:-1]):
                if mended or len(prior.key) < 2 or not prior.word.islower():
                    continue
                later = [w for link in typist.chain[spot + 1 :] for w in plain(link[1]).split()]
                tried = sorted(neighbours(prior.key), key=lambda w: (-COUNTS.get(w, 0), w))[:6]
                opened = engine.read(prior.context)
                for word in [prior.key, *tried]:
                    onward = engine.read(prior.context + prior.shown(word) + " ")
                    again.append((opened, [word], prior.key))
                    again.append((onward, later))
                looks.append((typist, spot, mark, tried))
        rescored = engine.score(again) if again else []
        at = 0
        for typist, spot, mark, tried in looks:
            sums = [rescored[at + 2 * n] + rescored[at + 2 * n + 1] for n in range(len(tried) + 1)]
            at += 2 * (len(tried) + 1)
            target = typist.chain[spot][0] if spot < len(typist.chain) else None
            if target is None or back is None:
                continue
            winner = max(range(1, len(sums)), key=sums.__getitem__, default=0)
            lead = short if short is not None and len(target.key) <= 3 else back
            stale = " ".join(link[1] for link in typist.chain[spot:]) + mark
            if winner and sums[winner] > sums[0] + lead and typist.field.endswith(stale):
                rest = stale[len(target.word) :]
                typist.field = typist.field[: -len(stale)] + target.shown(tried[winner - 1]) + rest
                typist.trace[-1] = typist.field
                typist.previous = None
                typist.chain = []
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
    parser.add_argument(
        "--back",
        type=float,
        default=None,
        help="the lead a neighbour of the previous word needs, once the next word is typed",
    )
    parser.add_argument("--reach", type=int, default=1, help="how many words back to look")
    parser.add_argument(
        "--short",
        type=float,
        default=None,
        help="the look-back lead for a word of three letters or fewer",
    )
    parser.add_argument(
        "--channel", type=float, default=None, help="weigh slips against the model: its weight"
    )
    parser.add_argument(
        "--mix",
        type=float,
        default=0.0,
        help="the share of the model's score read with the letters",
    )
    parser.add_argument(
        "--gate",
        type=float,
        default=0.0,
        help="the lead a reading needs over a real word, with --channel",
    )
    parser.add_argument(
        "--stranger", type=float, default=0.0, help="the same for a word on no list"
    )
    parser.add_argument(
        "--sigma", type=float, default=0.4, help="how far a thumb strays, in key widths"
    )
    parser.add_argument(
        "--twin", type=float, default=0.0, help="how often a letter is doubled or a double halved"
    )
    parser.add_argument(
        "--lax",
        type=float,
        help="the lead over a long word on no list, one slip from a real word",
    )
    parser.add_argument(
        "--cap", action="store_true", help="with --channel, keep to readings within --far slips"
    )
    parser.add_argument(
        "--costs",
        default="0.01,0.003,0.006,0.006",
        help="how often a letter is missed, added, doubled, or swapped with its neighbour",
    )
    parser.add_argument(
        "--longer", type=int, default=99, help="letters from which two slips still count"
    )
    parser.add_argument(
        "--long", type=int, default=7, help="how many letters make such a word long"
    )
    parser.add_argument(
        "--near", type=int, default=2, help="the most slips to a long word's candidates"
    )
    parser.add_argument(
        "--ranked",
        action="store_true",
        help="rank candidates by a word's place in the list, not its count",
    )
    parser.add_argument(
        "--doubt",
        type=float,
        help="a listed word this many times rarer than the reading is not trusted as a real word",
    )
    parser.add_argument(
        "--rare", type=int, default=0, help="only a listed word past this place is doubted"
    )
    parser.add_argument(
        "--vowel",
        type=float,
        default=0.0,
        help="how often one vowel is spelled for another, added, or swapped with the next",
    )
    parser.add_argument("--meant", type=int, default=6, help="candidates kept from the slips alone")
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
    Channel.OMIT, Channel.ADD, Channel.DOUBLE, Channel.SWAP = map(float, args.costs.split(","))
    Channel.VOWEL = args.vowel
    engine = Engine(args.run)
    kept = (
        WORK
        / f"channel-{args.lexicon}-{args.sigma}-{args.meant}-{args.twin}-{args.costs}-{args.near}-{args.ranked}-{args.vowel}.json"
    )
    channel = (
        Channel(args.sigma, args.meant, args.twin, args.near, args.ranked)
        if args.channel is not None
        else None
    )
    if channel and kept.exists():
        # The slips' scores depend only on these settings, so a later run reads them back.
        saved = json.loads(kept.read_text())
        channel.found = saved["found"]
        channel.scores = {tuple(k.split("\t")): v for k, v in saved["scores"].items()}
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
            args.back,
            args.reach,
            args.short,
            channel,
            args.channel or 1.0,
            args.mix,
            args.gate,
            args.stranger,
            args.lax,
            args.long,
            args.longer,
            args.cap,
            args.doubt,
            args.rare,
        )
        with (WORK / f"{args.tag}.{split}.log").open("w") as out:
            for typist in done:
                keys = typist.keys[:-1]
                out.write(f"PHRASE|{split}|Engine|{keys}|{'|'.join(typist.trace)}|\n")
                out.write(f"CHOICES|{split}|{keys}|{chr(9).join(typist.choices)}|\n")
        print(split, len(done))
    if channel:
        scores = {"\t".join(k): v for k, v in channel.scores.items()}
        kept.write_text(json.dumps({"found": channel.found, "scores": scores}))
