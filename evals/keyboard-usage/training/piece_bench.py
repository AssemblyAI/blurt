"""Replay the public keyboard benchmarks through the keyboard's correction rule in
Python, writing the log lines public_benchmarks.py scores.

  piece_bench.py RUN TAG [--splits t37k msfix mscomplete] [--file public.json] [rule flags]

This is the rule in `KeyboardSuggestions.swift`, flag for flag with its `Rule`. A change
to either belongs in both: the README gives the flags that match the shipped numbers."""

from __future__ import annotations

import argparse
import functools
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
    "shouldn't mustn't you're you've you'll you'd they're they've they'll they'd we've would've could've should've "
    "must've might've that's what's there's here's where's who's he's she's how's when's why's "
    "it'll that'll there'll who'll who've who'd what'll what've what'd where'd how'd that'd there'd it'd "
    "ain't y'all o'clock"
)
FIXED: dict[str, str] = {}
# Texting and technical shorthand: never a typo, however close a word is ("thx" is not "the").
SHORTHAND = set(
    "afaik asap atm bc bday brb bruh btw cuz dm dms fam ffs fomo fr ftw fwiw fyi gg gm gn gonna gotta "
    "hbu hmu hmm idc idk iirc ikr ily imho imo irl istg jk kinda lmao lmk lol lmfao mk nah ngl np npm nvm "
    "ofc omg omw plz pls ppl rn rofl smh sry tbh tbt tfw thx tldr tmi tmrw ttyl ty tysm wanna wbu wtf "
    "wth wya wyd min mins hr hrs xoxo ya yall yeet yep yolo yup api apis app apps cli css csv git gpt gui html http ide "
    "ios json llm pdf png repo sdk sql ssh url usb vpn wifi xml yaml".split()
)
ALPHABET = "abcdefghijklmnopqrstuvwxyz'"


@functools.lru_cache(maxsize=65536)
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
    "for or|was as|that than|them then|with will|have gave|can cab|just must|what that|when then|"
    "lets let's|id i'd|shed she'd|been bean|meet meat|you toy|my mu|for fir"
)
CONFUSIONS: dict[str, set[str]] = {}
for _group in CONFUSED.split("|"):
    for _word in _group.split():
        CONFUSIONS.setdefault(_word, set()).update(w for w in _group.split() if w != _word)


class Channel:
    """How likely a thumb aiming for one word types another: each key struck near its
    centre (blended with empirical phone substitution rates from typing37k's train fold),
    with now and then a letter missed, doubled, grazed, added or swapped with its neighbour.
    The candidates for a typed word are the real words within two such slips."""

    ROWS = ("qwertyuiop", "asdfghjkl", "zxcvbnm")
    OFFSETS = (0.0, 0.5, 1.5)
    OMIT, OMIT_FIRST, ADD, ADJ_ADD, DOUBLE, SWAP, NO_MARK, STRAY = (
        0.015,
        0.008,
        0.003,
        0.035,
        0.006,
        0.045,
        0.4,
        0.01,
    )
    # Spelling habits: vowel swaps ("wierd"), vowel/phonetic substitutions on longer words,
    # double-letter shifted taps ("cakk"->"call"), and distance-2 character slides ("fomr"->"from").
    VOWEL, VOWEL_SWAP, VOWELS = 0.02, 0.08, "aeiou"
    DOUBLE_SHIFT, SLIDE, PHONETIC_P = 0.35, 0.012, 0.015
    PHONETIC = {("c", "s"), ("s", "c"), ("z", "s"), ("s", "z"), ("k", "c"), ("c", "k")}
    EMPIRICAL_SWAPS = {
        "a": "e:425 s:212 o:137 q:128 w:37 i:16 u:11 z:9 n:9 y:5",
        "b": "v:431 n:293 h:144 d:54 p:36 m:12 g:6 s:6 j:6 k:6 r:6",
        "c": "v:400 x:336 s:149 a:26 n:21 f:17 g:13 o:13 d:9",
        "d": "s:559 f:226 t:45 r:34 g:34 x:27 e:22 p:12 c:11 n:9 z:5",
        "e": "r:364 w:308 a:135 d:49 s:45 i:31 o:24 l:12 t:9 y:8 u:5",
        "f": "d:371 g:269 s:118 t:75 r:70 c:32 n:16 e:11 h:11 w:5 j:5 l:5 o:5 p:5",
        "g": "h:409 f:295 v:100 d:57 c:39 q:28 t:21 e:11 b:11 k:7 o:7",
        "h": "g:421 j:331 b:143 n:22 y:15 w:13 u:13 r:11 t:9 l:9 k:7",
        "i": "o:434 u:341 j:83 k:37 l:36 e:28 a:21 t:13",
        "j": "h:448 k:276 n:103 i:103 f:34 t:34",
        "k": "l:322 j:281 m:99 h:64 o:53 g:41 n:35 e:35 d:29 t:18 i:18 b:6",
        "l": "k:651 p:93 m:70 i:52 o:47 r:41 e:23 n:12 w:6 s:6",
        "m": "n:844 k:93 l:24 w:10 e:10 c:7",
        "n": "m:425 b:418 s:26 t:25 j:20 r:14 c:13 k:11 h:7 l:6 a:6 f:6 u:6 i:6",
        "o": "i:626 p:183 k:86 a:30 l:25 e:22 u:10",
        "p": "o:775 l:171 t:17 f:8 m:8",
        "q": "w:846 a:77 g:77",
        "r": "t:471 e:405 f:36 d:27 s:22 n:8 y:5 p:5 l:5",
        "s": "a:520 d:303 z:33 t:27 e:25 c:25 n:18 r:17 w:9",
        "t": "y:392 r:366 g:78 f:42 s:30 d:25 i:21 n:10 e:8 l:7 w:7",
        "u": "i:561 y:291 h:59 o:36 j:23 e:18 a:9",
        "v": "c:532 b:363 r:29 n:23 w:23 g:12 x:12 t:6",
        "w": "e:632 q:149 s:67 t:48 h:37 a:26 m:11 r:7",
        "x": "c:696 s:130 z:87 t:43 k:22 d:22",
        "y": "t:500 u:267 h:82 g:48 e:40 i:20 n:10 r:8 d:8 w:6",
        "z": "x:600 s:200 c:200",
    }

    def __init__(
        self,
        sigma: float,
        keep: int,
        twin: float = 0.0,
        near: int = 2,
        ranked: bool = False,
        emp_blend: float = 0.4,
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
            gauss = {
                hit: (1 - self.STRAY) * weight / total + self.STRAY / 26
                for hit, weight in weights.items()
            }
            if emp_blend > 0 and aimed in self.EMPIRICAL_SWAPS:
                emp = {
                    k: float(v) / 1000.0
                    for item in self.EMPIRICAL_SWAPS[aimed].split()
                    for k, v in [item.split(":")]
                }
                p_same = gauss[aimed]
                p_err = max(1.0 - p_same, 1e-9)
                for hit in spots:
                    if hit == aimed:
                        self.emit[aimed, hit] = p_same
                    else:
                        g_cond = gauss[hit] / p_err
                        e_cond = emp.get(hit, 0.0) * 0.96 + 0.04 / 25.0
                        self.emit[aimed, hit] = p_err * (
                            (1.0 - emp_blend) * g_cond + emp_blend * e_cond
                        )
            else:
                for hit, prob in gauss.items():
                    self.emit[aimed, hit] = prob
        self.total = math.log(sum(COUNTS.values()) or 1)
        # Every real word under itself and 1-deletes; known words also under 2-deletes when near >= 2.
        self.index: dict[str, list[str]] = {}
        for word in REAL:
            if word[:1].isalpha():
                for form in {word, *(word[:i] + word[i + 1 :] for i in range(len(word)))}:
                    self.index.setdefault(form, []).append(word)
        self.index2: dict[str, list[str]] = {}
        if near >= 2:
            top_lex = {w for w, r in self.ranks.items() if r < 50_000} | set(KNOWN)
            for word in top_lex:
                if word[:1].isalpha() and len(word) >= 4:
                    d1 = {word[:i] + word[i + 1 :] for i in range(len(word))}
                    for form in d1 | {f[:i] + f[i + 1 :] for f in d1 for i in range(len(f))}:
                        self.index2.setdefault(form, []).append(word)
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
            active_vowel = self.VOWEL if len(word) >= 5 else 0.0
            active_phon = self.PHONETIC_P if len(word) >= 5 else 0.0
            for i in range(len(word) + 1):
                for j in range(len(typed) + 1):
                    aimed, hit = word[i - 1 : i], typed[j - 1 : j]
                    total = rows[i][j]
                    if i and j:
                        struck = self.emit.get((aimed, hit), float(aimed == hit) or self.STRAY / 26)
                        if aimed != hit:
                            if aimed in self.VOWELS and hit in self.VOWELS:
                                struck = max(struck, active_vowel)
                            elif active_phon and (aimed, hit) in self.PHONETIC:
                                struck = max(struck, active_phon)
                        total += rows[i - 1][j - 1] * struck
                        if j > 1 and typed[j - 2] == hit:
                            total += rows[i - 1][j - 2] * max(self.DOUBLE, self.twin) * struck
                        if i > 1 and j > 1 and typed[j - 2] == aimed != hit == word[i - 2]:
                            both = aimed in self.VOWELS and hit in self.VOWELS
                            total += rows[i - 2][j - 2] * max(
                                self.SWAP, self.VOWEL_SWAP if both else 0.0
                            )
                        if (
                            i > 1
                            and j > 1
                            and word[i - 2] == aimed
                            and typed[j - 2] == hit
                            and aimed != hit
                        ):
                            total += rows[i - 2][j - 2] * (self.DOUBLE_SHIFT * struck)
                        if i > 2 and j > 2:
                            a, b, c = word[i - 3], word[i - 2], aimed
                            x, y, z = typed[j - 3], typed[j - 2], hit
                            if (a, b, c) != (x, y, z) and (
                                (a == y and b == z and c == x) or (a == z and b == x and c == y)
                            ):
                                total += rows[i - 3][j - 3] * self.SLIDE
                    if i:
                        paired = aimed in (word[i - 2 : i - 1], word[i : i + 1])
                        silent = (
                            aimed == "s"
                            and word[i - 2 : i - 1] in ("c", "n")
                            and word[i : i + 1] == "c"
                        ) or (
                            aimed == "n" and word[i - 2 : i - 1] == "r" and word[i : i + 1] == "m"
                        )
                        base_om = self.OMIT_FIRST if i == 1 else self.OMIT
                        missed = max(base_om, self.twin) if (paired or silent) else base_om
                        total += rows[i - 1][j] * (self.NO_MARK if aimed == "'" else missed)
                    if j:
                        spelled = self.VOWEL / 5 if hit in self.VOWELS else 0.0
                        near_prev = self.emit.get((aimed, hit), 0.0) if i else 0.0
                        near_next = (
                            self.emit.get((word[i : i + 1], hit), 0.0) if i < len(word) else 0.0
                        )
                        grazed = max(near_prev, near_next) * self.ADJ_ADD
                        total += rows[i][j - 1] * max(self.ADD / 26, spelled, grazed)
                    rows[i][j] = total
            self.scores[typed, word] = math.log(rows[-1][-1] or 1e-300)
        return self.scores[typed, word]

    def candidates(self, typed: str) -> list[str]:
        """The real words a thumb most plausibly meant, by the slips alone and how common each is."""
        if typed not in self.found:
            d1 = {typed[:i] + typed[i + 1 :] for i in range(len(typed))}
            forms = {typed} | d1
            near = {w for form in forms for w in self.index.get(form, ())} - {typed}
            allow2 = (len(typed) > 4 or (len(typed) == 4 and typed not in REAL)) and self.near > 1
            if allow2:
                forms2 = forms | {f[:i] + f[i + 1 :] for f in d1 for i in range(len(f))}
                near |= {w for form in forms2 for w in self.index2.get(form, ())} - {typed}
            near = {w for w in near if edits(typed, w) <= (self.near if allow2 else 1)}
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
    if "'" in best:
        return False
    if len(key) <= 4:
        return best.startswith(key) or (prediction != key and prediction.startswith(key))
    return len(key) == 5 and prediction != key and prediction.startswith(key)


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
            and (all(c.islower() or c in "'’" for c in self.word[1:]) or held_shift(self.word))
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
        # A contraction missing its mark is read as the contraction ("icant").
        if FIXED.get(word) in KNOWN:
            return FIXED[word]
        return word if (len(word) > 1 or word in ("a", "i")) and word in KNOWN else None

    def readings(rest, left):
        found = [[word]] if (word := whole(rest)) else []
        if left > 1 and len(rest) > 1:
            for cut in range(1, len(rest)):
                if head := whole(rest[:cut]):
                    tail = rest[cut:]
                    tails = readings(tail, left - 1)
                    if tail[0] in "cvbnm":
                        tails = tails + readings(tail[1:], left - 1)
                    found += [[head, *t] for t in tails]
        return found

    return [r for r in readings(typed, parts) if len(r) > 1]


def loose_splits(
    typed: str, channel: Channel, ranks: dict[str, int], keep: int = 6
) -> list[tuple[float, list[str]]]:
    """Two words run together with a slip in one of them ("youlatwr"): one half is a common word
    as typed, the other one edit from a listed word. Each reading comes with the slip's
    log-probability, the likeliest few by that and how common both words are."""

    def common(word: str) -> bool:
        return (len(word) > 1 or word in ("a", "i")) and ranks.get(word, 999_999) < 5_000

    found: dict[tuple[str, str], tuple[float, float]] = {}
    for cut in range(1, len(typed)):
        for whole, slipped, first in (
            (typed[:cut], typed[cut:], True),
            (typed[cut:], typed[:cut], False),
        ):
            if len(slipped) < 3 or not common(whole):
                continue
            for word in neighbours(slipped):
                if word not in KNOWN or word in FIXED or len(word) < 3:
                    continue
                slip = channel.score(slipped, word)
                pair = (whole, word) if first else (word, whole)
                rank = slip + 0.5 * (channel.prior(word) + channel.prior(whole))
                found[pair] = max(found.get(pair, (-math.inf, 0.0)), (rank, slip))
    best = sorted(found.items(), key=lambda item: (-item[1][0], item[0]))[:keep]
    return [(slip, list(pair)) for pair, (_, slip) in best]


def held_shift(word: str) -> bool:
    """Shift held one letter too long ("THe"), and not an abbreviation's plural or a brand."""
    return (
        len(word) > 2
        and word[:2].isupper()
        and word[2:].islower()
        and (word[2:] != "s" or word.lower() in ("was", "his", "has", "yes"))
        and word.lower() not in ("phd", "ipad", "iphone", "ipod", "imac", "ios", "ebay", "djing")
    )


def is_inflected_real(word: str, ranks: dict[str, int], max_rank: int) -> bool:
    """Whether `word` is a regular English inflection of a common listed stem,
    rejecting consonant-doubling errors of a common inflected word ("occured", "begining")."""
    if max_rank <= 0 or len(word) < 5 or "'" in word:
        return False
    stems: list[str] = []
    suffix = ""
    if word.endswith("ing") and len(word) >= 6:
        suffix = "ing"
        base = word[:-3]
        stems.extend((base, base + "e"))
        if len(base) >= 3 and base[-1] == base[-2]:
            stems.append(base[:-1])
    elif word.endswith("ed") and len(word) >= 5:
        suffix = "ed"
        base = word[:-2]
        stems.extend((base, base + "e"))
        if base.endswith("i") and len(base) >= 3:
            stems.append(base[:-1] + "y")
        if len(base) >= 3 and base[-1] == base[-2]:
            stems.append(base[:-1])
    elif word.endswith("ies") and len(word) >= 5:
        suffix = "ies"
        stems.append(word[:-3] + "y")
    elif word.endswith("es") and len(word) >= 5:
        suffix = "es"
        stems.extend((word[:-2], word[:-1]))
    elif word.endswith("s") and not word.endswith("ss") and len(word) >= 5:
        suffix = "s"
        stems.append(word[:-1])
    elif word.endswith("ly") and len(word) >= 5:
        suffix = "ly"
        base = word[:-2]
        stems.append(base)
        if base.endswith("i"):
            stems.append(base[:-1] + "y")
    else:
        return False
    if not any(len(s) >= 3 and ranks.get(s, 999_999) < max_rank for s in stems):
        return False
    head = word[:3]
    for cand in neighbours(word):
        if ranks.get(cand, 999_999) < 5_000 and cand.startswith(head) and cand.endswith(suffix):
            return False
    return True


class Engine:
    def __init__(self, run: str):
        self.pieces = Pieces()
        self.model = PieceModel.from_pretrained(WORK / "runs" / run).eval()
        fallback = "mps" if torch.backends.mps.is_available() else "cpu"
        device = "cuda" if torch.cuda.is_available() else fallback
        self.model.to(device=device, dtype=torch.bfloat16 if device == "mps" else torch.float32)
        self.length = self.model.config.context
        self._word_ids: dict[str, list[int]] = {}
        self._codes: dict[str, list[int]] = {}

    def enc_word(self, word: str) -> list[int]:
        found = self._word_ids.get(word)
        if found is None:
            found = self.pieces.core.encode(word).ids
            self._word_ids[word] = found
        return found

    def word_code(self, word: str) -> list[int]:
        found = self._codes.get(word)
        if found is None:
            found = code(word)
            self._codes[word] = found
        return found

    def read(self, context: str) -> list[int]:
        ids = self.pieces.core.encode(context).ids
        return [START, *ids] if len(ids) < self.length else ids[-self.length :]

    def suggest(self, contexts, hints, keep=6):
        return suggest(self.model, self.pieces, contexts, hints, keep=keep)

    def score(self, pairs: list[tuple[Any, ...]]) -> list[float]:
        """The log-probability of each run of words after its context. Projects only the
        scored positions onto the 8,192-piece vocabulary to avoid large GPU->CPU transfers."""
        jobs = []  # (pair, context, pieces, the letters typed for it)
        for n, (context, words, *hint) in enumerate(pairs):
            seen = list(context)
            for word in words:
                part = self.enc_word(word)
                jobs.append((n, list(seen), part, hint[0] if hint else word))
                seen += part
        total = [0.0] * len(pairs)
        device = self.model.device
        emb_t = self.model.embedding.weight.T
        for at in range(0, len(jobs), BATCH):
            batch = jobs[at : at + BATCH]
            ids = np.zeros((len(batch), self.length), dtype=np.int64)
            typed = np.zeros((len(batch), self.length, LETTERS), dtype=np.int64)
            row_idx: list[int] = []
            pos_idx: list[int] = []
            tok_idx: list[int] = []
            pair_idx: list[int] = []
            for r, (n, context, part, word) in enumerate(batch):
                part = part[: self.length - 1]
                seen = (context + part[:-1])[-self.length :]
                ids[r, : len(seen)] = seen
                first = len(seen) - len(part)
                if word and letters(word):
                    typed[r, first : len(seen)] = self.word_code(word)
                if not part or min(part) <= START or first < 0:
                    total[n] = -math.inf
                else:
                    for k, p in enumerate(part):
                        row_idx.append(r)
                        pos_idx.append(first + k)
                        tok_idx.append(p)
                        pair_idx.append(n)
            if not row_idx:
                continue
            with torch.no_grad():
                t_ids = torch.from_numpy(ids).to(device)
                t_let = torch.from_numpy(typed).to(device)
                x = self.model.enter(self.model.embedding(t_ids) * 4.0)
                x = x + self.model.typed(self.model.letter(t_let).flatten(-2)) * (
                    t_let[..., :1] > 0
                )
                for block in self.model.blocks:
                    x = block(x)
                h = self.model.out(self.model.norm(x))
                h_sel = h[
                    torch.tensor(row_idx, device=device), torch.tensor(pos_idx, device=device)
                ]
                logits = (h_sel @ emb_t).float()
                lse = torch.logsumexp(logits, dim=-1)
                picked = logits[
                    torch.arange(len(tok_idx), device=device),
                    torch.tensor(tok_idx, device=device),
                ]
                lp = (picked - lse).cpu().tolist()
            for n, val in zip(pair_idx, lp, strict=True):
                total[n] += val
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
    hint_w: float | None = None,
    plain_w: float | None = None,
    gate_short: float | None = None,
    stranger_short: float | None = None,
    rank_prior: float = 0.0,
    unlisted_edit2: float = 0.0,
    first_diff: float = 0.0,
    inflect_rank: int = 0,
    back_ch_w: float = 0.6,
    back_hint_w: float = 0.65,
    back_plain_w: float = 0.5,
    back_apos: float = 0.5,
    back_conf: float = 3.0,
    name_gate: float = 0.2,
    name_lax: float = -3.4,
    name_rare_gate: float = 2.0,
    name_fluent: float = -13.5,
    loose: float | None = None,
    loose_fluent: float = -7.0,
):
    w_h = weight * mix if hint_w is None else hint_w
    w_p = weight * (1.0 - mix) if plain_w is None else plain_w
    g_short = gate if gate_short is None else gate_short
    s_short = stranger if stranger_short is None else stranger_short
    ranks = channel.ranks if channel and channel.ranks else {}
    max_rank = len(ranks) or len(REAL)
    inflect_cache: dict[str, bool] = {}

    def inflected_real(word: str) -> bool:
        if inflect_rank <= 0 or not ranks:
            return False
        val = inflect_cache.get(word)
        if val is None:
            val = is_inflected_real(word, ranks, inflect_rank)
            inflect_cache[word] = val
        return val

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
            # A missed Space with a slip in one of the two words, for a run of letters on no list.
            plan["loose"] = []
            if loose is not None and channel and len(current.key) >= 6 and current.key not in REAL:
                plan["loose"] = loose_splits(current.key, channel, ranks)
            plan["loosened"] = len(asks)
            asks += [(context, words, "") for _, words in plan["loose"]]
            plan["read"] = len(asks)
            asks += [(context, [w], h) for w in plan["meant"] for h in ("", current.key)]
            plan["typed"] = len(asks)
            asks.append((context, [current.key]) if current.key else (context, []))
            plan["shifts"], plan["kept"] = [], None
            previous = typist.previous
            if (
                previous
                and current.key
                and current.word[0].islower()
                and current.context == (previous[0].context + previous[1] + " ")[-192:]
            ):
                first = previous[0].key
                cur_unk = current.key not in KNOWN
                prev_unk = first not in KNOWN
                if cur_unk or prev_unk or (len(first) <= 4 and len(current.key) >= 3):
                    start = engine.read(previous[0].context)
                    moved = [[first[:-1], first[-1] + current.key]] if len(first) > 1 else []
                    if len(current.key) > 1:
                        moved.append([first + current.key[0], current.key[1:]])
                    if first and current.key:
                        moved.append([first + current.key])
                    plan["shifts"] = [
                        m
                        for m in moved
                        if all(w in KNOWN for w in m)
                        and (len(m) > 1 or cur_unk or prev_unk or current.key not in REAL)
                    ]
                    if plan["shifts"]:
                        plan["moved"] = len(asks)
                        asks += [(start, m, "") for m in plan["shifts"]]
                        plan["kept"] = len(asks)
                        asks.append((start, [*plain(previous[1]).split(), current.key], ""))
                        plan["shift_merge_lead"] = 0.0 if (cur_unk or prev_unk) else split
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
                max(
                    ((s, w) for s, w in others if bare(w) == bare(key) and w not in FIXED),
                    default=None,
                )
                if lead is not None
                else None
            )
            if (
                marked is None
                and lead is not None
                and channel
                and plan["meant"]
                and CONFUSIONS.get(key)
            ):
                at = plan["read"]
                conf_marked = [
                    (scores[at + 2 * n + 1], w)
                    for n, w in enumerate(plan["meant"])
                    if w in CONFUSIONS.get(key, ()) and bare(w) == bare(key) and w not in FIXED
                ]
                if conf_marked:
                    marked = max(conf_marked)
            if (
                listed or sure < 0
            ):  # sure < 0: every word, listed or not, must be beaten by the margin
                floor = scores[plan["typed"]] + (margin if listed else -sure)
            else:
                floor = math.log(sure) if sure > 0 else -math.inf
            correction = None
            if channel and plan["meant"]:
                # The slips and the model's reading of the sentence, weighed together.
                at = plan["read"]
                place = ranks.get(key, 0)
                inflected = (not listed or place >= rare) and inflected_real(key)
                is_real = listed or inflected
                stays = (
                    channel.score(key, key)
                    + w_h * scores[plan["typed"]]
                    + w_p * scores[plan["plain"]]
                    - (rank_prior * math.log(ranks.get(key, max_rank) + 2) if rank_prior else 0.0)
                )
                totals = []
                max_ed = far if (len(key) > 4 or (len(key) == 4 and not is_real)) else min(far, 1)
                name_blocked = name and (
                    key.endswith("'s") or (is_real and (inflected or place < rare))
                )
                if not name_blocked:
                    for n, w in enumerate(plan["meant"]):
                        if w in FIXED:
                            continue
                        if name and len(key) <= 6 and scores[at + 2 * n] < name_fluent:
                            continue
                        ed = edits(key, w)
                        if cap and ed > max_ed:
                            continue
                        sc = (
                            channel.score(key, w)
                            + w_h * scores[at + 2 * n + 1]
                            + w_p * scores[at + 2 * n]
                        )
                        if rank_prior:
                            sc -= rank_prior * math.log(ranks.get(w, max_rank) + 2)
                        if ed == 2 and not is_real:
                            sc -= unlisted_edit2
                        if not name and first_diff and is_real and w[0] != key[0]:
                            sc -= first_diff
                        totals.append((sc, w))
                top = max(totals) if totals else (-math.inf, key)
                # A long run of letters on no list, one slip from a real word, is seldom a new word.
                top_ed = edits(key, top[1])
                near_miss = (
                    lax is not None
                    and len(key) >= long
                    and (
                        top_ed <= (2 if len(key) >= longer else 1)
                        or (top_ed == 2 and channel.score(key, top[1]) >= -6.0)
                    )
                )
                doubted = (
                    listed
                    and not inflected
                    and doubt is not None
                    and place >= rare
                    and place >= doubt * (ranks.get(top[1], 0) + 1)
                )
                trusted = is_real and not doubted
                if name:
                    if name_blocked:
                        need = math.inf
                    elif not is_real:
                        need = name_lax if near_miss else name_gate
                    elif doubted:
                        need = name_rare_gate
                    else:
                        need = math.inf
                elif trusted:
                    need = g_short if len(key) <= 3 else gate
                elif near_miss and lax is not None:
                    need = lax
                else:
                    need = s_short if len(key) <= 4 else stranger
                best = top if (totals and top[0] > stays + need) else None
                floor = -math.inf
                if marked and marked[1] in plan["meant"]:
                    plain_marked = scores[at + 2 * plan["meant"].index(marked[1])]
                    if (
                        not plan["has_context"]
                        or "'" not in marked[1]
                        or plain_marked <= scores[plan["plain"]]
                    ):
                        marked = None
            # Both words must beat every one-word reading, typed letters included, by a lead.
            mended = None
            if plan["loose"] and channel and loose is not None and not name:
                at = plan["read"]
                alone = channel.score(key, key) + scores[plan["plain"]]
                for n, w in enumerate(plan["meant"]):
                    alone = max(alone, channel.score(key, w) + scores[at + 2 * n])
                reads = [
                    (slip + scores[plan["loosened"] + n], words)
                    for n, (slip, words) in enumerate(plan["loose"])
                    if scores[plan["loosened"] + n] >= 2 * loose_fluent
                ]
                if reads and max(reads)[0] > alone + loose:
                    mended = " ".join(max(reads)[1])
            if current.word == "i":
                correction = "I"
            elif key in SHORTHAND:
                pass
            elif len(key) < 2:
                pass
            elif not name and key in FIXED:
                if (
                    key == "im"
                    and channel
                    and "in" in plan["meant"]
                    and "i'm" in plan["meant"]
                    and scores[plan["read"] + 2 * plan["meant"].index("in")]
                    > scores[plan["read"] + 2 * plan["meant"].index("i'm")] + 2.0
                ):
                    correction = current.shown("in")
                else:
                    correction = current.shown(FIXED[key])
            elif not name and apart:
                correction = current.shown(apart[1])
            elif mended:
                correction = current.shown(mended)
            elif not name and marked and marked[0] > scores[plan["typed"]] + lead:
                correction = current.shown(marked[1])
            elif best and best[0] > floor and not is_fragment(key, best[1], plan["prediction"]):
                correction = current.shown(best[1])
            elif listed and current.shown(key) != current.word and plain(current.shown(key)) == key:
                correction = current.shown(key)
            span = None
            if not name and plan["shifts"] and typist.previous:
                kept_plain = scores[plan["kept"]]
                merge_lead = plan["shift_merge_lead"]
                scored_shifts = []
                for n, m in enumerate(plan["shifts"]):
                    sc = scores[plan["moved"] + n]
                    fl = -12.0 if len(m) == 1 else -7.5 * len(m)
                    if sc >= fl:
                        scored_shifts.append((sc, m))
                if scored_shifts:
                    top_shift = max(scored_shifts)
                    req_lead = merge_lead if len(top_shift[1]) == 1 else 1.0
                    if top_shift[0] > kept_plain + req_lead:
                        span = typist.previous[1] + " " + current.word
                        correction = typist.previous[0].shown(
                            " ".join(
                                current.shown(w) if n else w for n, w in enumerate(top_shift[1])
                            )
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
            # Looking back: previous word is read again with right-hand context (typed=False).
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
            for spot, (prior, committed_raw, _) in enumerate(typist.chain[:-1]):
                if " " in committed_raw or len(prior.key) < 2 or prior.key in SHORTHAND:
                    continue
                sentence_start = not prior.context.strip() or prior.sentence
                proper_noun = prior.word[0].isupper() and not sentence_start
                allow_name_lb = (
                    proper_noun and prior.key not in REAL and not prior.key.endswith("'s")
                )
                if (proper_noun and not allow_name_lb) or not all(
                    c.islower() or c in "'’" for c in prior.word[1:]
                ):
                    continue
                committed = plain(committed_raw)
                later = [w for link in typist.chain[spot + 1 :] for w in plain(link[1]).split()]
                if not later:
                    continue
                if channel:
                    pool = channel.candidates(prior.key)
                    # Keep 1-edit neighbours ranked by channel + confusions
                    n1 = sorted(
                        neighbours(prior.key),
                        key=lambda w: -(channel.score(prior.key, w) + 0.5 * channel.prior(w)),
                    )[:6]
                    pool = list(
                        dict.fromkeys(
                            [
                                *n1,
                                *CONFUSIONS.get(prior.key, ()),
                                *(CONFUSIONS.get(committed, ()) if committed != prior.key else ()),
                            ]
                        )
                    )
                else:
                    pool = sorted(neighbours(prior.key), key=lambda w: (-COUNTS.get(w, 0), w))[:6]
                tried = [w for w in pool if w != committed and w not in FIXED]
                if not tried:
                    continue
                opened = engine.read(prior.context)
                for cand in [committed, *tried]:
                    onward = engine.read(prior.context + prior.shown(cand) + " ")
                    again.append((opened, [cand], prior.key))
                    again.append((opened, [cand], ""))
                    again.append((onward, later, ""))
                looks.append((typist, spot, mark, committed, committed_raw, tried))
        rescored = engine.score(again) if again else []
        at = 0
        for typist, spot, mark, committed, committed_raw, tried in looks:
            target = typist.chain[spot][0] if spot < len(typist.chain) else None
            count = len(tried) + 1
            if target is None or back is None:
                at += 3 * count
                continue
            key = target.key
            bare_k = bare(key)
            if channel:
                kept_s = (
                    back_ch_w * channel.score(key, committed)
                    + back_hint_w * rescored[at]
                    + back_plain_w * rescored[at + 1]
                    + rescored[at + 2]
                )
            else:
                kept_s = rescored[at] + rescored[at + 2]
            base_lead = short if short is not None and len(key) <= 3 else back
            confs = CONFUSIONS.get(key, set()) | (
                CONFUSIONS.get(committed, set()) if committed != key else set()
            )
            best_idx = 0
            best_margin = 0.0
            for n, cand in enumerate(tried, start=1):
                h_s, p_s, nxt_s = (
                    rescored[at + 3 * n],
                    rescored[at + 3 * n + 1],
                    rescored[at + 3 * n + 2],
                )
                if channel:
                    cand_s = (
                        back_ch_w * channel.score(key, cand)
                        + back_hint_w * h_s
                        + back_plain_w * p_s
                        + nxt_s
                    )
                else:
                    cand_s = h_s + nxt_s
                is_apos = bare(cand) == bare_k and ("'" in cand or "'" in key)
                if is_apos:
                    needed = back_apos
                elif committed != key:
                    needed = 0.5
                elif cand in confs:
                    needed = back_conf
                else:
                    needed = base_lead
                margin_val = cand_s - (kept_s + needed)
                if margin_val > best_margin:
                    best_margin = margin_val
                    best_idx = n
            at += 3 * count
            stale = " ".join(link[1] for link in typist.chain[spot:]) + mark
            if best_idx and typist.field.endswith(stale):
                rest = stale[len(committed_raw) :]
                typist.field = (
                    typist.field[: -len(stale)] + target.shown(tried[best_idx - 1]) + rest
                )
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
        default="0.015,0.003,0.006,0.045",
        help="how often a letter is missed, added, doubled, or swapped with its neighbour",
    )
    parser.add_argument("--omit-first", type=float, default=0.008)
    parser.add_argument("--adj-add", type=float, default=0.035)
    parser.add_argument("--vowel-swap", type=float, default=0.08)
    parser.add_argument("--emp-blend", type=float, default=0.4)
    parser.add_argument("--hint-w", type=float, default=None)
    parser.add_argument("--plain-w", type=float, default=None)
    parser.add_argument("--gate-short", type=float, default=None)
    parser.add_argument("--stranger-short", type=float, default=None)
    parser.add_argument("--rank-prior", type=float, default=0.0)
    parser.add_argument("--unlisted-edit2", type=float, default=0.0)
    parser.add_argument("--first-diff", type=float, default=0.0)
    parser.add_argument("--inflect-rank", type=int, default=0)
    parser.add_argument("--back-ch-w", type=float, default=0.6)
    parser.add_argument("--back-hint-w", type=float, default=0.65)
    parser.add_argument("--back-plain-w", type=float, default=0.5)
    parser.add_argument("--back-apos", type=float, default=0.5)
    parser.add_argument("--back-conf", type=float, default=3.0)
    parser.add_argument("--name-gate", type=float, default=0.2)
    parser.add_argument("--name-lax", type=float, default=-3.4)
    parser.add_argument("--name-rare-gate", type=float, default=2.0)
    parser.add_argument("--name-fluent", type=float, default=-13.5)
    parser.add_argument(
        "--loose",
        type=float,
        default=None,
        help="lead two run-together words with a slip in one need over every one-word reading",
    )
    parser.add_argument("--loose-fluent", type=float, default=-7.0)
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
        REAL.clear()
        REAL.update(KNOWN)
        for line in (WORK / "lexicon.tsv").read_text().splitlines():
            word, pages, _ = line.split("\t")
            COUNTS[word] = int(pages)
            if int(pages) >= args.lexicon:
                REAL.add(word)
    if args.fixed:
        FIXED.update({bare(word): word for word in CONTRACTIONS.split()})
    Channel.OMIT, Channel.ADD, Channel.DOUBLE, Channel.SWAP = map(float, args.costs.split(","))
    Channel.OMIT_FIRST = args.omit_first
    Channel.ADJ_ADD = args.adj_add
    Channel.VOWEL = args.vowel
    Channel.VOWEL_SWAP = args.vowel_swap
    engine = Engine(args.run)
    kept = (
        WORK
        / f"channel-v3-{args.lexicon}-{args.sigma}-{args.meant}-{args.twin}-{args.costs}-{args.omit_first}-{args.adj_add}-{args.vowel}-{args.vowel_swap}-{args.emp_blend}-{args.near}-{args.ranked}.json"
    )
    channel = (
        Channel(args.sigma, args.meant, args.twin, args.near, args.ranked, emp_blend=args.emp_blend)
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
            hint_w=args.hint_w,
            plain_w=args.plain_w,
            gate_short=args.gate_short,
            stranger_short=args.stranger_short,
            rank_prior=args.rank_prior,
            unlisted_edit2=args.unlisted_edit2,
            first_diff=args.first_diff,
            inflect_rank=args.inflect_rank,
            back_ch_w=args.back_ch_w,
            back_hint_w=args.back_hint_w,
            back_plain_w=args.back_plain_w,
            back_apos=args.back_apos,
            back_conf=args.back_conf,
            name_gate=args.name_gate,
            name_lax=args.name_lax,
            name_rare_gate=args.name_rare_gate,
            name_fluent=args.name_fluent,
            loose=args.loose,
            loose_fluent=args.loose_fluent,
        )
        with (WORK / f"{args.tag}.{split}.log").open("w") as out:
            for typist in done:
                keys = typist.keys[:-1]
                out.write(f"PHRASE|{split}|Engine|{keys}|{'|'.join(typist.trace)}|\n")
                out.write(f"CHOICES|{split}|{keys}|{chr(9).join(typist.choices)}|\n")
        print(split, len(done), flush=True)
    if channel:
        scores = {"\t".join(k): v for k, v in channel.scores.items()}
        kept.write_text(json.dumps({"found": channel.found, "scores": scores}))
