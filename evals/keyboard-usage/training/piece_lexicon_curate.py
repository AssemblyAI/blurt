# /// script
# requires-python = ">=3.11"
# dependencies = ["wordfreq>=3.1", "pyspellchecker>=0.9"]
# ///
"""Curate and Zipf-rank `lexicon.txt` and `words.txt` from open orthographic sources.

Combines:
- Open orthographic validation: `/usr/share/dict/web2` (public-domain Webster's 2nd)
  and `pyspellchecker` (160k OpenSubtitles-derived dictionary, MIT).
- Multi-domain English Zipf frequencies: `wordfreq` (`en`, `large`; Apache 2.0 / CC BY-SA 4.0).
- A 1-edit confusable-typo ratio filter (`ratio_zipf = 1.5`, ~30x rarer than a 1-edit
  dictionary neighbor) to admit genuine modern terms (`venmo`, `airpods`, `sriracha`, `tbh`)
  while blocking web misspellings (`recieve`, `definately`, `teh`, `standford`).
- Strict 1- and 2-letter closed classes and exclusion of bare apostrophe-dropped contractions.

Usage (from `evals/keyboard-usage/training`):
  uv run piece_lexicon_curate.py [--dry-run]
"""

from __future__ import annotations

import argparse
import re
from pathlib import Path

import wordfreq
from spellchecker import SpellChecker

SHIPPED = Path(__file__).resolve().parents[3] / "App/BlurtiOS/BlurtKeyboard/NextWord"
WORD_RE = re.compile(r"^[a-z]+(?:'[a-z]+)?$")
ALPHABET = "abcdefghijklmnopqrstuvwxyz'"

CONTRACTIONS_FULL = frozenset(
    (
        "i'm i've don't doesn't didn't isn't wasn't aren't weren't haven't hasn't hadn't can't "
        "won't couldn't wouldn't shouldn't mustn't needn't shan't you're you've you'll you'd "
        "they're they've they'll they'd we've would've could've should've must've might've "
        "that's what's there's here's where's who's he's she's how's when's why's it'll that'll "
        "there'll who'll who've who'd what'll what've what'd where'd how'd that'd there'd it'd "
        "ain't y'all o'clock ma'am"
    ).split()
)
CONTRACTIONS_BARE = frozenset(w.replace("'", "") for w in CONTRACTIONS_FULL)
SPLIT_SHORT = frozenset(
    "a i am an as at be by do go he hi if in is it me my no of oh ok on or so to up us we".split()
)
SPLIT_EXCLUDED = frozenset({"ing", "mor"})


def edits1(word: str) -> set[str]:
    splits = [(word[:i], word[i:]) for i in range(len(word) + 1)]
    deletes = {left + right[1:] for left, right in splits if right}
    transposes = {
        left + right[1] + right[0] + right[2:] for left, right in splits if len(right) > 1
    }
    replaces = {left + ch + right[1:] for left, right in splits if right for ch in ALPHABET}
    inserts = {left + ch + right for left, right in splits for ch in ALPHABET}
    return deletes | transposes | replaces | inserts


def curate(
    cur_lex: list[str],
    web2_path: Path = Path("/usr/share/dict/web2"),
    split_limit: int = 25_000,
) -> tuple[list[str], list[str]]:
    cur_rank = {w: i for i, w in enumerate(cur_lex)}
    cur_set = set(cur_lex)
    allowed_short = ({w for w in cur_lex if len(w) <= 2} | {"a", "i"}) - CONTRACTIONS_BARE

    web2 = {
        line.strip().lower()
        for line in web2_path.read_text().splitlines()
        if WORD_RE.match(line.strip().lower())
    }
    pyspell = {w for w in SpellChecker().word_frequency.dictionary.keys() if WORD_RE.match(w)}
    dict_words = web2 | pyspell | CONTRACTIONS_FULL
    wf_words = [w for w in wordfreq.iter_wordlist("en", wordlist="large") if WORD_RE.match(w)]

    zipf_cache: dict[str, float] = {}

    def zf(word: str) -> float:
        val = zipf_cache.get(word)
        if val is None:
            val = float(wordfreq.zipf_frequency(word, "en"))
            zipf_cache[word] = val
        return val

    high_dict = {w: zf(w) for w in dict_words if zf(w) >= 2.5}

    def is_regular_inflection(word: str) -> bool:
        for suf in ("ing", "ed", "ies", "es", "s", "ly"):
            if word.endswith(suf) and len(word) >= len(suf) + 3:
                base = word[: -len(suf)]
                stems = [base + "y"] if suf == "ies" else [base, base + "e"]
                if suf in ("ed", "ly") and base.endswith("i"):
                    stems.append(base[:-1] + "y")
                if len(base) >= 3 and base[-1] == base[-2]:
                    stems.append(base[:-1])
                if any(stem in dict_words and zf(stem) >= 3.0 for stem in stems):
                    return True
        return False

    def is_confusable_typo(word: str, ratio_zipf: float) -> bool:
        wz = zf(word)
        for nb in edits1(word):
            nz = high_dict.get(nb)
            if nz is not None and nz >= wz + ratio_zipf:
                return True
        return False

    selected: set[str] = set()
    for word in set(wf_words) | cur_set:
        if (len(word) <= 2 and word not in allowed_short) or word in CONTRACTIONS_BARE:
            continue
        wz = zf(word)
        if wz < 1.5:
            continue
        if word in web2 or word in CONTRACTIONS_FULL or wz >= 3.5:
            selected.add(word)
        elif word in pyspell:
            if wz >= 2.6 or is_regular_inflection(word) or not is_confusable_typo(word, 1.8):
                selected.add(word)
        elif wz >= 2.2 and (is_regular_inflection(word) or not is_confusable_typo(word, 1.5)):
            selected.add(word)
        elif (
            word in cur_set
            and wz >= 1.8
            and (is_regular_inflection(word) or not is_confusable_typo(word, 1.5))
        ):
            selected.add(word)

    for word in CONTRACTIONS_FULL:
        if len(word) > 2 or word in allowed_short:
            selected.add(word)

    lexicon = sorted(selected, key=lambda w: (-zf(w), cur_rank.get(w, 999_999), w))
    split_words = [
        w
        for w in lexicon
        if (len(w) <= 2 and w in SPLIT_SHORT)
        or (len(w) >= 3 and w in dict_words and w not in SPLIT_EXCLUDED)
    ][:split_limit]
    return lexicon, split_words


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dry-run", action="store_true", help="Print counts without writing files")
    args = parser.parse_args()

    cur_lex = [
        line.strip() for line in (SHIPPED / "lexicon.txt").read_text().splitlines() if line.strip()
    ]
    lexicon, split_words = curate(cur_lex)
    print(f"lexicon.txt: {len(cur_lex):,} -> {len(lexicon):,} words")
    print(f"words.txt:   {len(split_words):,} split words")
    if not args.dry_run:
        (SHIPPED / "lexicon.txt").write_text("\n".join(lexicon) + "\n")
        (SHIPPED / "words.txt").write_text("<unk>\n" + "\n".join(split_words) + "\n")


if __name__ == "__main__":
    main()
