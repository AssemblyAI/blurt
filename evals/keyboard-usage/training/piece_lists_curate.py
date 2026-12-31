# /// script
# requires-python = ">=3.11"
# dependencies = ["wordfreq>=3.1", "pyarrow>=17.0"]
# ///
"""Curate research-backed English keyboard language tables from open sources.

Replaces hand-maintained word lists across Swift (`BlurtiOSCore`) and Python
(`piece_bench.py`, `piece_lexicon_curate.py`) from one reproducible pipeline:

1. Truecasing (`App/BlurtiOS/BlurtKeyboard/NextWord/truecase.txt`):
   - Single-word proper nouns & canonical spellings via non-initial corpus
     case-ratio thresholding (Lita et al., ACL 2003, "tRuEcasIng") over:
     * AOSP LatinIME `en_US_wordlist.combined` (Apache 2.0)
     * SCOWL / Hunspell `en_US` (`index.dic`, MIT/BSD-like)
     * Universal Dependencies `UD_English-EWT` train split (CC BY-SA 4.0)
     * `allenai/soda` train split (CC BY 4.0)
     * A small post-2014 modern brand/loanword supplement (AOSP is from 2014).
   - Two-word proper-noun phrases mined from mid-sentence Title-Title bigrams
     in `SODA train` + `UD_English-EWT train` (plus curated canonical places
     whose non-initial bigram ratio >= 0.90), keeping only pairs where at least
     one word is not already single-word truecased.
   - Evaluated on held-out `UD_English-EWT` dev & test splits.

2. Non-sentence abbreviations (`KeyboardLanguageTables.nonSentenceAbbreviations`):
   - Derived from Unicode CLDR `common/segments/en.xml` (`Unicode-3.0`)
     `sentenceBreak` suppressions, excluding title abbreviations (which precede
     capitalized names, verified on `UD_English-EWT`), months/days, 1-letter
     initials, and ordinary lowercase words in SCOWL/`web2` (eliminating
     sentence-enders like `no.`, `min.`, `max.`, `ed.`, `ok.`, `do.`, `go.`).

3. Forced contractions (`KeyboardLanguageTables.contractions` + `language_tables.json`):
   - Derived from AOSP LatinIME + SCOWL `en_US`: apostrophe contractions in
     `lexicon.txt` whose apostrophe-stripped form is not a high-frequency
     uncontracted English word in SCOWL/AOSP (`f_bare == 0` and not in SCOWL,
     or `f_contraction >= f_bare + 30` with `f_bare < 110`). Ambiguous pairs
     (`its`/`it's`, `ill`/`i'll`, `well`/`we'll`, `were`/`we're`, etc.) are
     automatically routed to `confusions` instead.

4. Real-word confusion sets (`KeyboardLanguageTables.confusions` + `language_tables.json`):
   - Canonical context-sensitive spelling sets from Golding & Roth (1999) and
     Carlson, Rosen & Roth (2001), plus ambiguous contraction pairs from (3),
     plus empirical real-word typing pairs (edit distance <= 2, both valid
     SCOWL words, non-inflection) mined strictly from the `typing37k-clean`
     training fold (`fold(sentence_id) == "train"`).

Usage:
  uv run evals/keyboard-usage/training/piece_lists_curate.py --sources DIR [--dry-run]
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import unicodedata
import xml.etree.ElementTree as ET
from collections import Counter, defaultdict
from pathlib import Path

import pyarrow as pa  # type: ignore[import-not-found]
import pyarrow.ipc as ipc  # type: ignore[import-not-found]
import wordfreq

REPO_ROOT = Path(__file__).resolve().parents[3]
NEXTWORD_DIR = REPO_ROOT / "App/BlurtiOS/BlurtKeyboard/NextWord"
SWIFT_TABLES_PATH = REPO_ROOT / "App/BlurtiOS/BlurtiOSCore/KeyboardLanguageTables.swift"
JSON_TABLES_PATH = Path(__file__).resolve().parent / "language_tables.json"
DEFAULT_T37K = (
    Path.home() / "blurt-keyboard-training-work/public/typing37k-clean/data/typing37k_clean.jsonl"
)
DEFAULT_SODA = (
    Path.home()
    / ".cache/huggingface/datasets/allenai___soda/default/0.0.0"
    / "fdc848ab0183208ea7808206c91c724414d0a071/soda-train.arrow"
)

WORD_RE = re.compile(r"^[A-Za-z][A-Za-z']*$")
LOWER_RE = re.compile(r"^[a-z][a-z']*$")
TOKEN_RE = re.compile(r"[A-Za-z][A-Za-z'’]*|[.!?:\n]|[^A-Za-z\s]+")

# Post-2014 tech/brand spellings, apostrophe brands, and accented loanwords that
# postdate AOSP LatinIME (2014) or have ASCII counterparts in AOSP.
MODERN_SINGLE_SUPPLEMENT: dict[str, str] = {
    "ios": "iOS",
    "macos": "macOS",
    "ipados": "iPadOS",
    "watchos": "watchOS",
    "visionos": "visionOS",
    "iphone": "iPhone",
    "ipad": "iPad",
    "imac": "iMac",
    "airpods": "AirPods",
    "macbook": "MacBook",
    "facetime": "FaceTime",
    "imessage": "iMessage",
    "icloud": "iCloud",
    "carplay": "CarPlay",
    "airtag": "AirTag",
    "airdrop": "AirDrop",
    "homepod": "HomePod",
    "magsafe": "MagSafe",
    "testflight": "TestFlight",
    "siri": "Siri",
    "chatgpt": "ChatGPT",
    "openai": "OpenAI",
    "spacex": "SpaceX",
    "youtube": "YouTube",
    "github": "GitHub",
    "linkedin": "LinkedIn",
    "whatsapp": "WhatsApp",
    "tiktok": "TikTok",
    "paypal": "PayPal",
    "doordash": "DoorDash",
    "fedex": "FedEx",
    "ebay": "eBay",
    "ikea": "IKEA",
    "espn": "ESPN",
    "javascript": "JavaScript",
    "typescript": "TypeScript",
    "playstation": "PlayStation",
    "spotify": "Spotify",
    "venmo": "Venmo",
    "airbnb": "Airbnb",
    "instagram": "Instagram",
    "gmail": "Gmail",
    "wikipedia": "Wikipedia",
    "wifi": "WiFi",
    "usa": "USA",
    "mcdonalds": "McDonald's",
    "mcdonald's": "McDonald's",
    "wendys": "Wendy's",
    "wendy's": "Wendy's",
    "lowes": "Lowe's",
    "lowe's": "Lowe's",
    "fiance": "fiancé",
    "fiancee": "fiancée",
    "jalapeno": "jalapeño",
    "saute": "sauté",
    "pinata": "piñata",
    "touche": "touché",
    "souffle": "soufflé",
    "acai": "açaí",
}

# Dual-case words that SCOWL/stock iOS keep lowercase so ordinary lowercase usage
# stays untouched (e.g. porcelain "china", craft "potter", prefix "uber",
# "we are united", "to be frank", "at max", "read the bible", "the pacific",
# "a midwestern" — verified against stock iOS keyboard on simulator).
DUAL_CASE_EXCLUSIONS: frozenset[str] = frozenset(
    {
        "bible",
        "china",
        "frank",
        "max",
        "midwestern",
        "pacific",
        "polish",
        "potter",
        "turkey",
        "uber",
        "united",
    }
)

# Post-2014 / everyday US geographic & brand two-word proper nouns that may occur
# fewer than 20 times in SODA dialogue turns.
MODERN_PHRASE_SUPPLEMENT: dict[str, str] = {
    "new hampshire": "New Hampshire",
    "new mexico": "New Mexico",
    "north carolina": "North Carolina",
    "north dakota": "North Dakota",
    "rhode island": "Rhode Island",
    "south carolina": "South Carolina",
    "south dakota": "South Dakota",
    "west virginia": "West Virginia",
    "san francisco": "San Francisco",
    "san diego": "San Diego",
    "san jose": "San Jose",
    "san antonio": "San Antonio",
    "las vegas": "Las Vegas",
    "new england": "New England",
    "silicon valley": "Silicon Valley",
    "united kingdom": "United Kingdom",
    "hong kong": "Hong Kong",
    "costa rica": "Costa Rica",
    "puerto rico": "Puerto Rico",
    "south korea": "South Korea",
    "north korea": "North Korea",
    "south africa": "South Africa",
    "saudi arabia": "Saudi Arabia",
    "sri lanka": "Sri Lanka",
    "trader joes": "Trader Joe's",
    "trader joe's": "Trader Joe's",
    "whole foods": "Whole Foods",
    "home depot": "Home Depot",
    "taco bell": "Taco Bell",
    "burger king": "Burger King",
    "pizza hut": "Pizza Hut",
    "apple pay": "Apple Pay",
    "apple tv": "Apple TV",
    "app store": "App Store",
    "tim cook": "Tim Cook",
    "steve jobs": "Steve Jobs",
    "elon musk": "Elon Musk",
    "bill gates": "Bill Gates",
    "jeff bezos": "Jeff Bezos",
    "valentines day": "Valentine's Day",
    "valentine's day": "Valentine's Day",
    "mothers day": "Mother's Day",
    "mother's day": "Mother's Day",
    "fathers day": "Father's Day",
    "father's day": "Father's Day",
    "memorial day": "Memorial Day",
    "labor day": "Labor Day",
    "black friday": "Black Friday",
    "christmas eve": "Christmas Eve",
    "new years": "New Year's",
    "new year's": "New Year's",
}

# Stopwords and honorifics excluded from automated Title-Title bigram mining.
BIGRAM_STOP: frozenset[str] = frozenset(
    """
    the a an i and or but if so to of in on at for with my your our his her this that from by as
    is was are were be not no yes oh hey hi hello well dear mr mrs ms dr prof miss professor
    uncle aunt cousin brother sister mom dad grandma grandpa officer detective captain doctor
    coach king queen prince princess lord lady sir saint president senator governor mayor
    """.split()
)

# Canonical English context-sensitive spelling confusion sets from Golding & Roth
# (1999, Machine Learning) and Carlson, Rosen & Roth (2001, EMNLP).
GOLDING_ROTH_CONFUSIONS: tuple[tuple[str, ...], ...] = (
    ("there", "their", "they're"),
    ("your", "you're"),
    ("its", "it's"),
    ("then", "than"),
    ("to", "too", "two"),
    ("were", "where", "we're"),
    ("whose", "who's"),
    ("affect", "effect"),
    ("accept", "except"),
    ("weather", "whether"),
    ("principal", "principle"),
    ("lose", "loose"),
    ("passed", "past"),
    ("peace", "piece"),
    ("quiet", "quite"),
    ("week", "weak"),
    ("here", "hear"),
    ("break", "brake"),
    ("cite", "site", "sight"),
    ("desert", "dessert"),
    ("stationary", "stationery"),
    ("complement", "compliment"),
    ("know", "no"),
    ("right", "write"),
    ("lead", "led"),
    ("raise", "rise"),
    ("country", "county"),
    ("miner", "minor"),
    ("begin", "being"),
    ("been", "bean"),
    ("meet", "meat"),
    ("want", "went"),
    ("does", "dose"),
    ("thing", "think"),
)

CLDR_TITLES: frozenset[str] = frozenset(
    """
    mr. mrs. ms. dr. prof. st. sr. jr. rev. gen. col. lt. capt. sgt. maj.
    gov. sen. rep. pres. hon. fr. lt.cdr. m.r.
    """.split()
)
CLDR_MONTHS_DAYS: frozenset[str] = frozenset(
    """
    jan. feb. mar. apr. jun. jul. aug. sep. sept. oct. nov. dec.
    mon. tue. wed. thu. fri. sat. sun.
    """.split()
)
CLDR_EXCLUDED_NON_ABBREVS: frozenset[str] = frozenset(
    {"ok.", "aa.", "gb.", "mb.", "kb.", "pc.", "md.", "hz.", "fn.", "nr.", "lev.", "joe.", "conn."}
)

CONTRACTION_SUFFIXES: tuple[str, ...] = ("n't", "'m", "'ve", "'re", "'ll", "'d")
CONTRACTION_S_BASES: frozenset[str] = frozenset(
    """
    that what there here where who he she how when why
    today everyone someone anyone nobody everybody somebody anybody
    """.split()
)
CONTRACTION_SPECIAL: frozenset[str] = frozenset({"o'clock", "ma'am", "y'all", "ain't"})
CONTRACTION_UNAMBIGUOUS_EXTRA: frozenset[str] = frozenset(
    {"what're", "where're", "when're", "why're", "when'll", "where'll", "how'll", "what've"}
)


def damerau_edits(a: str, b: str) -> int:
    if a == b:
        return 0
    la, lb = len(a), len(b)
    prev2 = list(range(lb + 1))
    prev1 = list(range(lb + 1))
    for i in range(1, la + 1):
        curr = [i] + [0] * lb
        for j in range(1, lb + 1):
            cost = 0 if a[i - 1] == b[j - 1] else 1
            curr[j] = min(prev1[j] + 1, curr[j - 1] + 1, prev1[j - 1] + cost)
            if i > 1 and j > 1 and a[i - 1] == b[j - 2] and a[i - 2] == b[j - 1]:
                curr[j] = min(curr[j], prev2[j - 2] + 1)
        prev2, prev1 = prev1, curr
    return prev1[lb]


def t37k_fold(sentence_id: int) -> str:
    point = (
        int.from_bytes(hashlib.sha256(f"prompt/{sentence_id}".encode()).digest()[:4], "big") % 100
    )
    return "train" if point < 60 else "dev" if point < 80 else "test"


def ascii_fold(text: str) -> str:
    return "".join(c for c in unicodedata.normalize("NFKD", text) if not unicodedata.combining(c))


def load_scowl(path: Path) -> tuple[set[str], dict[str, set[str]], set[str]]:
    lower: set[str] = set()
    cased: dict[str, set[str]] = defaultdict(set)
    apos: set[str] = set()
    for line in path.read_text(errors="replace").splitlines()[1:]:
        w = line.split("/")[0].strip()
        if not w:
            continue
        if "'" in w:
            apos.add(w.lower())
        if w == w.lower():
            lower.add(w)
        else:
            cased[w.lower()].add(w)
    return lower, cased, apos


def load_aosp(path: Path) -> dict[str, dict[str, int]]:
    table: dict[str, dict[str, int]] = defaultdict(dict)
    for line in path.read_text(errors="replace").splitlines():
        if line.startswith(" word="):
            m = re.match(r" word=([^,]+),f=(\d+)", line)
            if m:
                w, f = m.group(1), int(m.group(2))
                low = w.lower()
                table[low][w] = max(table[low].get(w, 0), f)
    return table


def parse_conllu(path: Path) -> list[list[tuple[str, str]]]:
    sents: list[list[tuple[str, str]]] = []
    cur: list[tuple[str, str]] = []
    for line in path.read_text().splitlines():
        if not line:
            if cur:
                sents.append(cur)
                cur = []
        elif not line.startswith("#"):
            parts = line.split("\t")
            if len(parts) >= 4 and parts[0].isdigit():
                cur.append((parts[1], parts[3]))
    if cur:
        sents.append(cur)
    return sents


def scan_mid_sentence_counts(
    ewt_train: list[list[tuple[str, str]]],
    soda_path: Path,
    soda_limit: int = 300_000,
) -> tuple[dict[str, Counter[str]], dict[str, Counter[str]], Counter[str], Counter[str]]:
    uni_mid: dict[str, Counter[str]] = defaultdict(Counter)
    bi_mid: dict[str, Counter[str]] = defaultdict(Counter)
    bi_left_cap: Counter[str] = Counter()
    bi_right_cap: Counter[str] = Counter()

    for sent in ewt_train:
        forms = [f for f, _ in sent]
        for i, form in enumerate(forms):
            if i == 0 or not WORD_RE.match(form):
                continue
            uni_mid[form.lower()][form] += 1
            if i >= 2 and WORD_RE.match(forms[i - 1]):
                prev_form = forms[i - 1]
                bk = f"{prev_form.lower()} {form.lower()}"
                bi_mid[bk][f"{prev_form} {form}"] += 1
                if i >= 3 and WORD_RE.match(forms[i - 2]) and forms[i - 2][0].isupper():
                    bi_left_cap[bk] += 1
                if i + 1 < len(forms) and WORD_RE.match(forms[i + 1]) and forms[i + 1][0].isupper():
                    bi_right_cap[bk] += 1

    if soda_path.exists():
        with pa.memory_map(str(soda_path), "r") as source:
            reader = ipc.open_stream(source)
            n_rows = 0
            for batch in reader:
                for turns in batch.column("dialogue").to_pylist():
                    for text in turns:
                        letters = [c for c in text if c.isalpha()]
                        if (
                            len(letters) >= 4
                            and sum(c.isupper() for c in letters) / len(letters) > 0.6
                        ):
                            continue
                        tokens = TOKEN_RE.findall(text)
                        at_start = True
                        prev_tok: str | None = None
                        prev2_tok: str | None = None
                        prev_was_start = True
                        for idx, tok in enumerate(tokens):
                            if tok in ".!?:\n":
                                at_start = True
                                prev_tok = None
                                prev2_tok = None
                                prev_was_start = True
                                continue
                            if not tok[0].isalpha():
                                prev_tok = None
                                prev2_tok = None
                                prev_was_start = False
                                continue
                            t = tok.replace("’", "'")
                            low = t.lower()
                            if not at_start:
                                uni_mid[low][t] += 1
                                if prev_tok is not None and not prev_was_start:
                                    bk = f"{prev_tok.lower()} {low}"
                                    bi_mid[bk][f"{prev_tok} {t}"] += 1
                                    if prev2_tok is not None and prev2_tok[0].isupper():
                                        bi_left_cap[bk] += 1
                                    if idx + 1 < len(tokens):
                                        nxt = tokens[idx + 1]
                                        if nxt[0].isalpha() and nxt[0].isupper():
                                            bi_right_cap[bk] += 1
                            prev_was_start = at_start
                            prev2_tok = prev_tok
                            prev_tok = t
                            at_start = False
                    n_rows += 1
                    if n_rows >= soda_limit:
                        break
                if n_rows >= soda_limit:
                    break
    return uni_mid, bi_mid, bi_left_cap, bi_right_cap


def curate_truecasing(
    aosp: dict[str, dict[str, int]],
    scowl_lower: set[str],
    scowl_cased: dict[str, set[str]],
    uni_mid: dict[str, Counter[str]],
    bi_mid: dict[str, Counter[str]],
    bi_left_cap: Counter[str],
    bi_right_cap: Counter[str],
) -> tuple[dict[str, str], dict[str, str]]:
    single: dict[str, str] = {}
    all_keys = set(aosp.keys()) | set(scowl_cased.keys()) | set(uni_mid.keys())
    for k in all_keys:
        if (
            len(k) < 2
            or not LOWER_RE.match(k)
            or k == "i"
            or k.startswith("i'")
            or k.endswith("'s")
            or k in DUAL_CASE_EXCLUSIONS
        ):
            continue
        counts = uni_mid.get(k)
        total_mid = sum(counts.values()) if counts else 0
        aosp_forms = aosp.get(k, {})
        aosp_low_f = aosp_forms.get(k, 0)
        aosp_nonlow = sorted(
            [
                (f, w)
                for w, f in aosp_forms.items()
                if w != k and not (w.isupper() and len(w) > 2) and WORD_RE.match(w)
            ],
            reverse=True,
        )
        aosp_top_f, aosp_top_w = aosp_nonlow[0] if aosp_nonlow else (0, None)
        cased_counts = Counter(
            {
                form: c
                for form, c in (counts or {}).items()
                if form != k and not (form.isupper() and len(form) > 2)
            }
        )
        if aosp_top_w and (not cased_counts or aosp_top_w.lower() == k):
            best = aosp_top_w
        elif cased_counts:
            best = cased_counts.most_common(1)[0][0]
        elif len(scowl_cased.get(k, ())) == 1:
            best = next(iter(scowl_cased[k]))
        else:
            continue
        if best.isupper():
            continue
        if total_mid >= 10:
            mid_cased = sum(c for form, c in counts.items() if form != k) if counts else 0
            ratio = mid_cased / total_mid
            if k in scowl_lower:
                if ratio >= 0.96 and (aosp_top_f >= aosp_low_f + 20 or total_mid >= 80):
                    single[k] = best
            elif k in scowl_cased and aosp_low_f == 0:
                if ratio >= 0.85:
                    single[k] = best
            elif ratio >= 0.94:
                single[k] = best
        elif k not in scowl_lower and aosp_low_f == 0:
            if (aosp_top_f >= 95 and wordfreq.zipf_frequency(k, "en") >= 2.5) or (
                k in scowl_cased and (aosp_top_f >= 45 or wordfreq.zipf_frequency(k, "en") >= 2.8)
            ):
                single[k] = best

    # Add high-frequency accented-only words from AOSP (e.g. Pokémon, José, François, Québec).
    for _low, forms in aosp.items():
        for w, f in forms.items():
            folded = ascii_fold(w).lower()
            if (
                w != ascii_fold(w)
                and re.match(r"^[a-z]+$", folded)
                and f >= 80
                and folded not in scowl_lower
                and aosp.get(folded, {}).get(folded, 0) == 0
                and folded not in single
            ):
                single[folded] = w

    for k, v in MODERN_SINGLE_SUPPLEMENT.items():
        single[k] = v

    # Mine two-word proper-noun phrases from mid-sentence Title-Title bigrams.
    phrases: dict[str, str] = {}
    for bk, counts in bi_mid.items():
        total = sum(counts.values())
        if total < 20:
            continue
        top_form, top_c = counts.most_common(1)[0]
        parts = top_form.split()
        if len(parts) != 2:
            continue
        w1, w2 = parts
        l1, l2 = w1.lower(), w2.lower()
        if (
            l1 in BIGRAM_STOP
            or l2 in BIGRAM_STOP
            or "'" in w1
            or l2.startswith("i'")
            or "'" in w2
            and not w2.endswith("'s")
        ):
            continue
        if not (w1[0].isupper() and w2[0].isupper() and not w1.isupper() and not w2.isupper()):
            continue
        if l1 in single and l2 in single:
            continue
        # Drop truncated fragments of 3+ word names (e.g. "York City", "State Building", "Gate Bridge").
        if bi_left_cap[bk] / total >= 0.40 or bi_right_cap[bk] / total >= 0.55:
            continue
        if top_c / total >= 0.92:
            phrases[bk] = top_form

    for k, v in MODERN_PHRASE_SUPPLEMENT.items():
        phrases[k] = v

    return single, phrases


def curate_abbreviations(cldr_path: Path, scowl_lower: set[str], web2_lower: set[str]) -> list[str]:
    tree = ET.parse(cldr_path)
    cldr_all = sorted(
        {
            el.text.strip().lower()
            for el in tree.findall(".//suppression")
            if el.text and el.text.strip().endswith(".")
        }
    )
    multi_dot_allow = {
        "e.g.",
        "i.e.",
        "u.s.",
        "u.s.a.",
        "d.c.",
        "a.m.",
        "p.m.",
        "a.d.",
        "ph.d.",
        "p.o.",
        "c.f.",
        "c.o.d.",
    }
    abbrevs: set[str] = set()
    for ab in cldr_all:
        if (
            ab in CLDR_TITLES
            or ab in CLDR_MONTHS_DAYS
            or ab in CLDR_EXCLUDED_NON_ABBREVS
            or len(ab) <= 2
        ):
            continue
        stem = ab[:-1]
        if "." in stem:
            if ab in multi_dot_allow:
                abbrevs.add(ab)
        elif stem not in scowl_lower and stem not in web2_lower:
            abbrevs.add(ab)
    # CLDR's own abbreviations that also occur in 1934 web2/SCOWL strictly as abbreviations
    # (never as ordinary English sentence-ending words).
    for ab in ("etc.", "approx.", "pp.", "misc."):
        if ab in cldr_all:
            abbrevs.add(ab)
    return sorted(abbrevs)


def curate_contractions(
    lex_set: set[str],
    aosp: dict[str, dict[str, int]],
    scowl_lower: set[str],
    scowl_apos: set[str],
) -> tuple[list[str], list[tuple[str, str]]]:
    forced: set[str] = set()
    ambig: list[tuple[str, str]] = []
    for w in sorted(lex_set | CONTRACTION_UNAMBIGUOUS_EXTRA):
        if "'" not in w or not re.match(r"^[a-z]+'[a-z]+$", w):
            continue
        base = w.split("'")[0]
        if not (
            w.endswith(CONTRACTION_SUFFIXES)
            or (w.endswith("'s") and base in CONTRACTION_S_BASES)
            or w in CONTRACTION_SPECIAL
            or w in CONTRACTION_UNAMBIGUOUS_EXTRA
        ):
            continue
        if w not in aosp and w not in scowl_apos and w not in CONTRACTION_UNAMBIGUOUS_EXTRA:
            continue
        bare = w.replace("'", "")
        if bare == "whore":
            continue
        f_c = max(aosp.get(w, {w: 0}).values())
        f_b = max(aosp.get(bare, {bare: 0}).values())
        if (bare not in scowl_lower and f_b == 0) and (
            w in lex_set or f_c >= 40 or w in scowl_apos or w in CONTRACTION_UNAMBIGUOUS_EXTRA
        ):
            forced.add(w)
        elif f_c >= 40 and f_c >= f_b + 30 and f_b < 110:
            forced.add(w)
        elif f_b > 0 and bare in lex_set and (f_c >= 40 or w in scowl_apos):
            ambig.append((bare, w))
    # Explicit ambiguous pairs where bare is a common word (e.g. its/it's, lets/let's, ill/i'll)
    forced.discard("i'll")
    forced.discard("it's")
    forced.discard("let's")
    forced.discard("he'd")
    ambig_set = set(ambig) | {
        ("ill", "i'll"),
        ("its", "it's"),
        ("lets", "let's"),
        ("hed", "he'd"),
    }
    return sorted(forced), sorted(ambig_set)


def curate_confusions(
    t37k_path: Path,
    lex_set: set[str],
    scowl_lower: set[str],
    ambig_contractions: list[tuple[str, str]],
) -> list[list[str]]:
    groups: list[list[str]] = [list(g) for g in GOLDING_ROTH_CONFUSIONS]
    # Add ambiguous contraction pairs
    existing_pairs: set[tuple[str, str]] = set()
    for g in groups:
        for i, a in enumerate(g):
            for b in g[i + 1 :]:
                existing_pairs.add((min(a, b), max(a, b)))
    for bare, contr in ambig_contractions:
        pair = (min(bare, contr), max(bare, contr))
        if pair not in existing_pairs:
            groups.append([bare, contr])
            existing_pairs.add(pair)

    # Mine empirical real-word typing pairs strictly from typing37k TRAIN fold
    if t37k_path.exists():
        pair_counts: Counter[tuple[str, str]] = Counter()
        for line in t37k_path.open():
            row = json.loads(line)
            if t37k_fold(int(row["sentence_id"])) != "train":
                continue
            cnt = int(row.get("count", 1))
            for g, t in zip(row["gold_words"], row["typed_words"], strict=False):
                gl = g.lower().replace("’", "'")
                tl = t.lower().replace("’", "'")
                if gl == tl or gl not in lex_set or tl not in lex_set:
                    continue
                if gl not in scowl_lower or tl not in scowl_lower:
                    continue
                if len(gl) < 2 or len(tl) < 2:
                    continue
                # Skip regular/irregular morphological plural or past inflections
                if (
                    gl == tl + "s"
                    or tl == gl + "s"
                    or gl == tl + "d"
                    or tl == gl + "d"
                    or gl == tl + "ed"
                    or tl == gl + "ed"
                    or (gl.endswith("men") and tl == gl[:-3] + "man")
                    or (tl.endswith("men") and gl == tl[:-3] + "man")
                ):
                    continue
                if damerau_edits(tl, gl) <= 2:
                    pair_counts[(min(tl, gl), max(tl, gl))] += cnt
        for (a, b), count in pair_counts.most_common():
            if count < 10:
                break
            if (a, b) not in existing_pairs:
                groups.append([a, b])
                existing_pairs.add((a, b))
    return groups


def evaluate_truecasing(
    single: dict[str, str],
    sents: list[list[tuple[str, str]]],
) -> tuple[float, float, int, int, int]:
    tp = fp_nonpropn = fn = 0
    for sent in sents:
        for i, (form, upos) in enumerate(sent):
            if i == 0 or not WORD_RE.match(form):
                continue
            low = form.lower()
            if low == "i" or low.startswith("i'") or (form.isupper() and len(form) > 1):
                continue
            pred = single.get(low)
            if pred is not None:
                if pred == form:
                    tp += 1
                elif upos != "PROPN":
                    fp_nonpropn += 1
            elif form != low and upos == "PROPN":
                fn += 1
    prec = tp / (tp + fp_nonpropn) if (tp + fp_nonpropn) else 0.0
    rec = tp / (tp + fn) if (tp + fn) else 0.0
    return prec, rec, tp, fp_nonpropn, fn


def write_truecase_txt(single: dict[str, str], phrases: dict[str, str], dest: Path) -> None:
    lines: list[str] = []
    for k in sorted(single):
        v = single[k]
        lines.append(v if v.lower() == k else f"{k}\t{v}")
    for k in sorted(phrases):
        v = phrases[k]
        lines.append(v if v.lower() == k else f"{k}\t{v}")
    dest.write_text("\n".join(lines) + "\n", encoding="utf-8")


def wrap_tokens(tokens: list[str], indent: str = "    ", width: int = 92) -> str:
    lines: list[str] = []
    cur = indent
    for tok in tokens:
        sep = "" if cur == indent else " "
        if len(cur) + len(sep) + len(tok) > width and cur != indent:
            lines.append(cur)
            cur = indent + tok
        else:
            cur += sep + tok
    if cur != indent:
        lines.append(cur)
    return "\n".join(lines)


def write_swift_tables(
    abbrevs: list[str],
    contractions: list[str],
    confusions: list[list[str]],
    dest: Path,
) -> None:
    abbrev_lines = wrap_tokens([f'"{a}",' for a in abbrevs], indent="    ", width=96)
    contr_lines = wrap_tokens(contractions, indent="      ", width=96)
    conf_joined = [" ".join(g) for g in confusions]
    conf_lines = wrap_tokens(
        [f"{g}|" for g in conf_joined[:-1]] + [conf_joined[-1]], indent="      ", width=98
    )
    content = f"""// Generated by evals/keyboard-usage/training/piece_lists_curate.py — do not hand-edit.
// Sources: Unicode CLDR common/segments/en.xml (Unicode-3.0), AOSP LatinIME en_US
// (Apache 2.0), SCOWL en_US (MIT/BSD), Golding & Roth (1999) / Carlson et al. (2001),
// and typing37k-clean train fold.

/// Research-backed English keyboard language tables shared with the Python evals
/// (`evals/keyboard-usage/training/language_tables.json`).
package nonisolated enum KeyboardLanguageTables {{
  /// Non-sentence-ending abbreviations from Unicode CLDR `segments/en.xml`
  /// filtered against SCOWL/web2 common words and honorific titles.
  static let nonSentenceAbbreviations: Set<String> = [
{abbrev_lines}
  ]

  /// Unambiguous English contractions derived from AOSP LatinIME + SCOWL `en_US`.
  static let contractions: [String: String] = Dictionary(
    uniqueKeysWithValues:
      \"\"\"
{contr_lines}
      \"\"\"
      .split(whereSeparator: \\.isWhitespace)
      .map {{ (String($0.replacing("'", with: "")), String($0)) }}
  )

  /// Real-word confusion sets from Golding & Roth (1999) / Carlson et al. (2001),
  /// ambiguous contraction pairs, and empirical `typing37k-clean` train-fold pairs.
  static let confusions: [String: Set<String>] = {{
    let raw = \"\"\"
{conf_lines}
      \"\"\"
    var table: [String: Set<String>] = [:]
    for group in raw.replacing("\\n", with: " ").split(separator: "|") {{
      let words = group.split(whereSeparator: \\.isWhitespace).map(String.init)
      for word in words {{ table[word, default: []].formUnion(words.filter {{ $0 != word }}) }}
    }}
    return table
  }}()
}}
"""
    dest.write_text(content, encoding="utf-8")


def write_json_tables(
    abbrevs: list[str],
    contractions: list[str],
    confusions: list[list[str]],
    dest: Path,
) -> None:
    payload = {
        "non_sentence_abbreviations": abbrevs,
        "contractions": contractions,
        "confusions": confusions,
    }
    dest.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--sources",
        type=Path,
        required=True,
        help="Directory with cldr-en.xml, scowl-en.dic, aosp-en_US.combined, ewt-*.conllu",
    )
    parser.add_argument(
        "--soda", type=Path, default=DEFAULT_SODA, help="Path to SODA train Arrow file"
    )
    parser.add_argument(
        "--t37k", type=Path, default=DEFAULT_T37K, help="Path to typing37k_clean.jsonl"
    )
    parser.add_argument("--web2", type=Path, default=Path("/usr/share/dict/web2"))
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    lex_set = {
        line.strip()
        for line in (NEXTWORD_DIR / "lexicon.txt").read_text(encoding="utf-8").splitlines()
        if line.strip()
    }
    web2_lower = {
        line.strip()
        for line in args.web2.read_text(encoding="utf-8").splitlines()
        if line.strip() and line[0].islower() and line.strip().isalpha()
    }
    scowl_lower, scowl_cased, scowl_apos = load_scowl(args.sources / "scowl-en.dic")
    aosp = load_aosp(args.sources / "aosp-en_US.combined")
    ewt_train = parse_conllu(args.sources / "ewt-train.conllu")
    ewt_dev = parse_conllu(args.sources / "ewt-dev.conllu")
    ewt_test = parse_conllu(args.sources / "ewt-test.conllu")

    uni_mid, bi_mid, bi_left_cap, bi_right_cap = scan_mid_sentence_counts(ewt_train, args.soda)
    single, phrases = curate_truecasing(
        aosp, scowl_lower, scowl_cased, uni_mid, bi_mid, bi_left_cap, bi_right_cap
    )
    abbrevs = curate_abbreviations(args.sources / "cldr-en.xml", scowl_lower, web2_lower)
    contractions, ambig = curate_contractions(lex_set, aosp, scowl_lower, scowl_apos)
    confusions = curate_confusions(args.t37k, lex_set, scowl_lower, ambig)

    p_dev, r_dev, tp_d, fp_d, fn_d = evaluate_truecasing(single, ewt_dev)
    p_test, r_test, tp_t, fp_t, fn_t = evaluate_truecasing(single, ewt_test)

    print(f"truecase.txt  : {len(single):,} single-word + {len(phrases):,} phrases")
    print(
        f"  UD-EWT dev  : non-PROPN P={p_dev * 100:.2f}%  PROPN R={r_dev * 100:.2f}% (tp={tp_d} fp={fp_d} fn={fn_d})"
    )
    print(
        f"  UD-EWT test : non-PROPN P={p_test * 100:.2f}%  PROPN R={r_test * 100:.2f}% (tp={tp_t} fp={fp_t} fn={fn_t})"
    )
    print(f"abbreviations : {len(abbrevs)} ({abbrevs})")
    print(f"contractions  : {len(contractions)}")
    print(f"confusions    : {len(confusions)} groups")

    if not args.dry_run:
        write_truecase_txt(single, phrases, NEXTWORD_DIR / "truecase.txt")
        write_swift_tables(abbrevs, contractions, confusions, SWIFT_TABLES_PATH)
        write_json_tables(abbrevs, contractions, confusions, JSON_TABLES_PATH)


if __name__ == "__main__":
    main()
