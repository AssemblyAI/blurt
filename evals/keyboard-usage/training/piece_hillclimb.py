"""Reusable offline CPU evaluator and rule/channel hillclimber on typing37k's dev fold.

Because the 3.9M model weights are frozen, computing candidate log-probabilities once on
GPU/MPS (`cache`) lets `eval` and `tune` re-score all ~57k dev word positions on CPU in
<0.5 seconds per rule/channel configuration — never touching the held-out test fold.

Usage (from evals/keyboard-usage/training with PYTHONPATH=../benchmarks):
  python3 piece_hillclimb.py cache RUN          # one-time model pass -> $WORK/dev_cache.json
  python3 piece_hillclimb.py eval [flags]       # instant CPU score + top FPs & missed typos
  python3 piece_hillclimb.py tune [--cap 0.05]  # coordinate-ascent rule + channel hillclimb
"""

from __future__ import annotations

import argparse
import functools
import json
import math
import re
import time
from collections import Counter
from dataclasses import asdict, dataclass, replace
from pathlib import Path
from typing import Any

import numpy as np
import torch

import piece_bench as pb_mod
import piece_model as pm_mod
import public_benchmarks as bench
from nextword_model import SHIPPED, WORK

WORD_RE = re.compile(r"[^\W\d_]+(?:['’][^\W\d_]+)*")


def load_lexicon() -> tuple[dict[str, int], set[str]]:
    lex_words = (SHIPPED / "lexicon.txt").read_text().splitlines()
    known = set((SHIPPED / "words.txt").read_text().splitlines()[1:])
    ranks = {word: idx for idx, word in enumerate(lex_words)}
    for word in sorted(known):
        ranks.setdefault(word, len(ranks))
    return ranks, known


def hidden_out(
    model: pm_mod.PieceModel, input_ids: torch.Tensor, letters: torch.Tensor
) -> torch.Tensor:
    """Run transformer blocks + norm + out projection, returning [B, T, emb] before vocab matmul."""
    x = model.enter(model.embedding(input_ids) * 4.0)
    x = x + model.typed(model.letter(letters).flatten(-2)) * (letters[..., :1] > 0)
    for block in model.blocks:
        x = block(x)
    return model.out(model.norm(x))


def build_cache(run: str, cache_path: Path) -> None:
    """One-time GPU/MPS pass over typing37k's dev fold; writes `cache_path`."""
    t0 = time.time()
    ranks, known = load_lexicon()
    pb_mod.REAL.clear()
    pb_mod.REAL.update(ranks)
    real = set(ranks)

    del1: dict[str, list[str]] = {}
    for w in sorted(real, key=lambda x: ranks[x]):
        if w[:1].isalpha():
            for f in {w, *(w[:i] + w[i + 1 :] for i in range(len(w)))}:
                del1.setdefault(f, []).append(w)

    del2: dict[str, list[str]] = {}
    top_lex = {w for w, r in ranks.items() if r < 50_000} | known
    for w in sorted(top_lex, key=lambda x: ranks[x]):
        if w[:1].isalpha() and len(w) >= 4:
            d1 = {w[:i] + w[i + 1 :] for i in range(len(w))}
            forms = {w} | d1 | {f[:i] + f[i + 1 :] for f in d1 for i in range(len(f))}
            for f in forms:
                del2.setdefault(f, []).append(w)

    @functools.lru_cache(maxsize=65536)
    def one_edit(word: str) -> list[str]:
        forms = {word, *(word[:i] + word[i + 1 :] for i in range(len(word)))}
        hits = {
            w
            for f in forms
            for w in del1.get(f, ())
            if w != word and abs(len(w) - len(word)) <= 1 and pb_mod.edits(word, w) <= 1
        }
        return sorted(hits, key=lambda w: ranks[w])

    @functools.lru_cache(maxsize=65536)
    def two_edit(word: str) -> list[str]:
        if len(word) < 4:
            return []
        d1 = {word[:i] + word[i + 1 :] for i in range(len(word))}
        forms = {word} | d1 | {f[:i] + f[i + 1 :] for f in d1 for i in range(len(f))}
        hits = {
            w
            for f in forms
            for w in del2.get(f, ())
            if w != word and abs(len(w) - len(word)) <= 2 and pb_mod.edits(word, w) == 2
        }
        return sorted(hits, key=lambda w: ranks[w])[:24]

    pieces = pm_mod.Pieces()
    model = pm_mod.PieceModel.from_pretrained(WORK / "runs" / run).eval()
    device = torch.device(
        "cuda"
        if torch.cuda.is_available()
        else "mps"
        if torch.backends.mps.is_available()
        else "cpu"
    )
    model.to(device=device, dtype=torch.bfloat16 if device.type == "mps" else torch.float32)
    length = model.config.context
    emb_t = model.embedding.weight.T

    word_ids_cache: dict[str, list[int]] = {}

    def enc_word(w: str) -> list[int]:
        res = word_ids_cache.get(w)
        if res is None:
            res = pieces.core.encode(w).ids
            word_ids_cache[w] = res
        return res

    def read_ctx(ctx: str) -> list[int]:
        ids = pieces.core.encode(ctx).ids
        return [pm_mod.START, *ids] if len(ids) < length else ids[-length:]

    t37k_path = bench.fetch(bench.T37K, "data/typing37k_clean.jsonl")
    dev_rows = [
        r
        for r in bench.rows(t37k_path)
        if r["status"] != "removed"
        and bench.fold(r["sentence_id"]) == "dev"
        and bench.replayable(r["typed_text"])
    ]
    positions: list[dict[str, Any]] = []
    for row in dev_rows:
        text = row["typed_text"]
        matches = list(WORD_RE.finditer(text))
        if len(matches) != len(row["typed_words"]):
            continue
        typed_plain = [bench.plain(w) for w in row["typed_words"]]
        for idx, m in enumerate(matches):
            raw = m.group()
            key = bench.plain(raw)
            prior = text[: m.start()][-192:]
            gold = {
                bench.plain(row["gold_words"][idx]),
                *(bench.plain(a) for a in row["gold_alts"][idx]),
            }
            last_ch = prior.rstrip(" ")[-1:]
            sentence_start = (not prior.strip()) or (last_ch in ("\n", ".", "!", "?"))
            ok = (
                len(key) <= 24
                and pb_mod.letters(key)
                and (not prior or prior[-1].isspace() or prior[-1] in '([“"')
                and raw[0].isalpha()
                and all(c.islower() or c in "'’" for c in raw[1:])
            )
            next_key = ""
            if idx + 1 < len(matches) and text[m.end() : matches[idx + 1].start()] == " ":
                nk = typed_plain[idx + 1]
                if pb_mod.letters(nk) and len(nk) <= 24:
                    next_key = nk
            positions.append(
                {
                    "key": key,
                    "raw": raw,
                    "ctx_ids": read_ctx(prior),
                    "sentence_start": sentence_start,
                    "ok": ok,
                    "gold": gold,
                    "count": row["count"],
                    "next_key": next_key,
                    "is_typo": key not in gold,
                }
            )

    elig = [i for i, p in enumerate(positions) if p["ok"] and len(p["key"]) >= 2]
    found_all = pm_mod.suggest(
        model,
        pieces,
        [positions[i]["ctx_ids"] for i in elig],
        [positions[i]["key"] for i in elig],
        beams=5,
        depth=4,
        keep=6,
    )
    jobs: list[tuple[list[int], list[int], str]] = []
    job_key_to_idx: dict[tuple[tuple[int, ...], tuple[int, ...], str], int] = {}

    def add_job(ctx: list[int], word: str, hint: str) -> int:
        p = enc_word(word)
        k = (tuple(ctx), tuple(p), hint)
        idx = job_key_to_idx.get(k)
        if idx is None:
            idx = len(jobs)
            job_key_to_idx[k] = idx
            jobs.append((ctx, p, hint))
        return idx

    base_ch = pb_mod.Channel(0.5, 16, 0.03, 1, True)
    pos_records: list[dict[str, Any]] = []
    for pos_i, beam_words in zip(elig, found_all, strict=True):
        p = positions[pos_i]
        key = p["key"]
        ctx = p["ctx_ids"]
        beam_real = [(sc, w) for sc, w in beam_words if w in real]
        n1 = one_edit(key)
        allow2 = len(key) >= 5 or (len(key) == 4 and key not in real)
        n2 = two_edit(key) if allow2 else []
        pool = list(dict.fromkeys(n1[:6] + n1 + n2))
        if len(pool) > 16:
            scored_p = sorted(
                pool,
                key=lambda w: (
                    -(base_ch.score(key, w) - 0.5 * math.log(ranks.get(w, len(ranks)) + 2))
                ),
            )
            pool = list(dict.fromkeys(n1[:6] + scored_p[:14]))
        confs = pb_mod.CONFUSIONS.get(key, set())
        cands = list(dict.fromkeys([key, *(w for _, w in beam_real), *pool, *confs]))
        cands = [
            w
            for w in cands
            if w == key or pb_mod.edits(key, w) <= (2 if allow2 else 1) or w in confs
        ]
        plain_j = {w: add_job(ctx, w, "") for w in cands}
        hinted_j = {w: add_job(ctx, w, key) for w in cands}
        next_plain_j: dict[str, int] = {}
        nk = p["next_key"]
        if nk:
            lb_cands = list(dict.fromkeys([key, *n1[:10], *confs]))
            if len(lb_cands) > 14:
                lb_top = sorted(
                    lb_cands[1:],
                    key=lambda w: (
                        -(base_ch.score(key, w) - 0.5 * math.log(ranks.get(w, len(ranks)) + 2))
                    ),
                )[:12]
                lb_cands = list(dict.fromkeys([key, *lb_top, *confs]))
            for w in lb_cands:
                next_plain_j[w] = add_job((ctx + enc_word(w))[-length:], nk, "")
        pos_records.append(
            {
                "key": key,
                "raw": p["raw"],
                "sentence_start": p["sentence_start"],
                "has_context": len(ctx) > 1,
                "gold": p["gold"],
                "count": p["count"],
                "next_key": nk,
                "beam": beam_real,
                "plain_j": plain_j,
                "hinted_j": hinted_j,
                "next_plain_j": next_plain_j,
            }
        )

    scores = [0.0] * len(jobs)
    for at in range(0, len(jobs), 4096):
        batch = jobs[at : at + 4096]
        ids = np.zeros((len(batch), length), dtype=np.int64)
        typed = np.zeros((len(batch), length, pm_mod.LETTERS), dtype=np.int64)
        row_idx: list[int] = []
        pos_idx: list[int] = []
        tok_idx: list[int] = []
        job_idx: list[int] = []
        for r, (ctx, part, hint) in enumerate(batch):
            j_global = at + r
            part = part[: length - 1]
            seen = (ctx + part[:-1])[-length:]
            ids[r, : len(seen)] = seen
            first = len(seen) - len(part)
            if hint and pb_mod.letters(hint):
                typed[r, first : len(seen)] = pm_mod.code(hint)
            if not part or min(part) <= pm_mod.START or first < 0:
                scores[j_global] = -math.inf
            else:
                for k, tok in enumerate(part):
                    row_idx.append(r)
                    pos_idx.append(first + k)
                    tok_idx.append(tok)
                    job_idx.append(j_global)
        if not row_idx:
            continue
        with torch.no_grad():
            h = hidden_out(
                model, torch.from_numpy(ids).to(device), torch.from_numpy(typed).to(device)
            )
            proj = (
                h[torch.tensor(row_idx, device=device), torch.tensor(pos_idx, device=device)]
                @ emb_t
            ).float()
            targets = torch.tensor(tok_idx, device=device).unsqueeze(-1)
            lp = torch.log_softmax(proj, dim=-1).gather(-1, targets).squeeze(-1).cpu().tolist()
        for jg, val in zip(job_idx, lp, strict=True):
            scores[jg] += val

    compact = [
        {
            "key": rec["key"],
            "raw": rec["raw"],
            "sentence_start": rec["sentence_start"],
            "has_context": rec["has_context"],
            "gold": sorted(rec["gold"]),
            "count": rec["count"],
            "next_key": rec["next_key"],
            "pred0": rec["beam"][0][1] if rec["beam"] else "",
            "beam": rec["beam"],
            "plain": {w: scores[j] for w, j in rec["plain_j"].items()},
            "hinted": {w: scores[j] for w, j in rec["hinted_j"].items()},
            "next_plain": {w: scores[j] for w, j in rec["next_plain_j"].items()},
        }
        for rec in pos_records
    ]
    other = {"typos": 0, "fixed": 0, "clean": 0, "changed": 0}
    for p in positions:
        if p["ok"] and len(p["key"]) >= 2:
            continue
        if p["is_typo"]:
            other["typos"] += p["count"]
            if p["raw"] == "i" and "i" in p["gold"]:
                other["fixed"] += p["count"]
        else:
            other["clean"] += p["count"]

    cache_path.parent.mkdir(parents=True, exist_ok=True)
    # `allow_nan=True` preserves `-inf` log-probabilities written for masked-out jobs.
    with cache_path.open("w", encoding="utf-8") as out:
        json.dump({"records": compact, "other": other}, out, allow_nan=True)
    print(
        f"Cached {len(compact)} dev positions ({len(jobs)} unique queries) to {cache_path} "
        f"in {time.time() - t0:.1f}s"
    )


@dataclass
class RuleConfig:
    w_ch: float = 1.0
    w_hint: float = 0.45
    w_plain: float = 0.35
    gate: float = 1.0
    gate_short: float = 1.5
    stranger: float = -0.4
    stranger_short: float = -0.3
    lax: float = -4.5
    long: int = 7
    longer: int = 8
    doubt: float = 2.5
    rare: int = 20_000
    mark: float = -2.0
    inflect_rank: int = 0
    rank_prior: float = 0.1
    unlisted_edit2: float = 0.0
    first_diff_pen: float = 0.2
    name_gate: float = 0.2
    name_lax: float = -3.4
    name_rare_gate: float = 2.0
    name_fluent: float = -13.5
    lb_on: bool = True
    lb_w_ch: float = 0.7
    lb_w_hint: float = 0.8
    lb_w_plain: float = 0.5
    lb_w_next: float = 1.0
    lb_lead: float = 0.5
    lb_short: float = 1.6
    lb_conf: float = 2.0
    lb_apos_lead: float = -1.0
    lb_on_corrected: bool = True
    lb_on_name: bool = True


def prepare_records(records: list[dict[str, Any]]) -> None:
    for rec in records:
        if not isinstance(rec["gold"], set):
            rec["gold"] = set(rec["gold"])
        if "edits" not in rec:
            key = rec["key"]
            rec["edits"] = {w: pb_mod.edits(key, w) for w in rec["hinted"]}


def _pick_weighed(
    rec: dict[str, Any],
    channel: pb_mod.Channel,
    cfg: RuleConfig,
    ranks: dict[str, int],
    forbidden: set[str],
    *,
    name: bool,
    in_lex: bool,
    inflected: bool,
    listed: bool,
    place: int,
    reach: int,
) -> str:
    key = rec["key"]
    if name and (key.endswith("'s") or (listed and (inflected or place < cfg.rare))):
        return key
    plain_map, hint_map, ed_map = rec["plain"], rec["hinted"], rec["edits"]
    max_rank = len(ranks)
    rank_bias = (
        (lambda w: cfg.rank_prior * math.log(ranks.get(w, max_rank) + 2))
        if cfg.rank_prior
        else (lambda _w: 0.0)
    )
    own = (
        cfg.w_ch * channel.score(key, key)
        + cfg.w_hint * hint_map[key]
        + cfg.w_plain * plain_map[key]
        - rank_bias(key)
    )
    best_w: str | None = None
    best_s = -1e9
    for w, h in hint_map.items():
        if w == key or w in forbidden or w not in ranks:
            continue
        if name and len(key) <= 6 and plain_map[w] < cfg.name_fluent:
            continue
        ed = ed_map[w]
        if ed > reach:
            continue
        s = cfg.w_ch * channel.score(key, w) + cfg.w_hint * h + cfg.w_plain * plain_map[w]
        s -= rank_bias(w)
        if ed == 2 and not listed:
            s -= cfg.unlisted_edit2
        if not name and cfg.first_diff_pen and listed and w[0] != key[0]:
            s -= cfg.first_diff_pen
        if s > best_s:
            best_s, best_w = s, w
    if best_w is None:
        return key
    slips = 2 if len(key) >= cfg.longer else 1
    top_ed = ed_map[best_w]
    near_miss = len(key) >= cfg.long and (
        top_ed <= slips or (top_ed == 2 and channel.score(key, best_w) >= -6.0)
    )
    doubted = (
        in_lex
        and not inflected
        and place >= cfg.rare
        and place >= cfg.doubt * (ranks.get(best_w, 0) + 1)
    )
    if name:
        need = (
            (cfg.name_lax if near_miss else cfg.name_gate)
            if not listed
            else (cfg.name_rare_gate if doubted else 1e9)
        )
    elif listed and not doubted:
        need = cfg.gate_short if len(key) <= 3 else cfg.gate
    elif near_miss:
        need = cfg.lax
    else:
        need = cfg.stranger_short if len(key) <= 4 else cfg.stranger
    return (
        best_w if best_s > own + need and not pb_mod.is_fragment(key, best_w, rec["pred0"]) else key
    )


def evaluate(
    records: list[dict[str, Any]],
    other: dict[str, int],
    channel: pb_mod.Channel,
    cfg: RuleConfig,
    ranks: dict[str, int],
    fixed_map: dict[str, str],
    *,
    collect_errors: bool = False,
) -> tuple[
    float, float, int, int, int, int, Counter[tuple[str, str, str]], Counter[tuple[str, str, str]]
]:
    typos = other["typos"]
    fixed = other["fixed"]
    clean = other["clean"]
    changed = other["changed"]
    forbidden = set(fixed_map.keys())
    inflect_cache: dict[str, bool] = {}
    fps: Counter[tuple[str, str, str]] = Counter()
    fns: Counter[tuple[str, str, str]] = Counter()

    for rec in records:
        key = rec["key"]
        raw = rec["raw"]
        gold = rec["gold"]
        cnt = rec["count"]
        is_typo = key not in gold
        name = raw[0].isupper() and not rec["sentence_start"]
        in_lex = key in ranks
        place = ranks.get(key, 0)
        inflected = False
        if (not in_lex or place >= cfg.rare) and cfg.inflect_rank > 0:
            cached = inflect_cache.get(key)
            if cached is None:
                cached = pb_mod.is_inflected_real(key, ranks, cfg.inflect_rank)
                inflect_cache[key] = cached
            inflected = cached
        listed = in_lex or inflected
        plain_map = rec["plain"]
        hint_map = rec["hinted"]
        ed_map = rec["edits"]
        reach = 2 if (len(key) > 4 or (len(key) == 4 and not listed)) else 1
        bare_k = pb_mod.bare(key)

        if key in pb_mod.SHORTHAND:
            out = key
        elif name:
            out = _pick_weighed(
                rec,
                channel,
                cfg,
                ranks,
                forbidden,
                name=True,
                in_lex=in_lex,
                inflected=inflected,
                listed=listed,
                place=place,
                reach=reach,
            )
        elif key in fixed_map and not (
            key == "im"
            and "in" in plain_map
            and "i'm" in plain_map
            and plain_map["in"] > plain_map["i'm"] + 2.0
        ):
            out = fixed_map[key]
        else:
            marked_w = None
            marked_h = -1e9
            for _, w in rec["beam"]:
                if w != key and pb_mod.bare(w) == bare_k and w not in forbidden and w in hint_map:
                    h = hint_map[w]
                    if h > marked_h:
                        marked_h = h
                        marked_w = w
            if marked_w is None:
                for w in pb_mod.CONFUSIONS.get(key, ()):
                    if w in hint_map and pb_mod.bare(w) == bare_k and w not in forbidden:
                        h = hint_map[w]
                        if h > marked_h:
                            marked_h = h
                            marked_w = w
            if marked_w is not None and (
                not rec["has_context"]
                or "'" not in marked_w
                or plain_map[marked_w] <= plain_map[key]
            ):
                marked_w = None

            if marked_w is not None and marked_h > hint_map[key] + cfg.mark:
                out = marked_w
            else:
                out = _pick_weighed(
                    rec,
                    channel,
                    cfg,
                    ranks,
                    forbidden,
                    name=False,
                    in_lex=in_lex,
                    inflected=inflected,
                    listed=listed,
                    place=place,
                    reach=reach,
                )

        if (
            cfg.lb_on
            and rec["next_plain"]
            and key not in pb_mod.SHORTHAND
            and (out == key or cfg.lb_on_corrected)
            and (
                raw.islower()
                or rec["sentence_start"]
                or (cfg.lb_on_name and not listed and not key.endswith("'s"))
            )
        ):
            np_map = rec["next_plain"]
            if out in np_map and out in hint_map:
                kept_lb = (
                    cfg.lb_w_ch * channel.score(key, out)
                    + cfg.lb_w_hint * hint_map[out]
                    + cfg.lb_w_plain * plain_map[out]
                    + cfg.lb_w_next * np_map[out]
                )
                base_lead = cfg.lb_short if len(key) <= 3 else cfg.lb_lead
                best_lb_w = None
                best_margin = 0.0
                confs = pb_mod.CONFUSIONS.get(key, set()) | pb_mod.CONFUSIONS.get(out, set())
                for w, np_s in np_map.items():
                    if w == out or w not in hint_map or w in forbidden or w not in ranks:
                        continue
                    ed = ed_map.get(w, 9)
                    if ed > 1 and w not in confs:
                        continue
                    is_apos = pb_mod.bare(w) == bare_k and ("'" in w or "'" in key)
                    if is_apos:
                        needed = cfg.lb_apos_lead
                    elif out != key:
                        needed = 0.5
                    elif w in confs:
                        needed = cfg.lb_conf
                    else:
                        needed = base_lead
                    s = (
                        cfg.lb_w_ch * channel.score(key, w)
                        + cfg.lb_w_hint * hint_map[w]
                        + cfg.lb_w_plain * plain_map[w]
                        + cfg.lb_w_next * np_s
                    )
                    margin = s - (kept_lb + needed)
                    if margin > best_margin:
                        best_margin = margin
                        best_lb_w = w
                if best_lb_w is not None:
                    out = best_lb_w

        if is_typo:
            typos += cnt
            if out in gold:
                fixed += cnt
            elif collect_errors:
                fns[(key, next(iter(gold)), out)] += cnt
        else:
            clean += cnt
            if out not in gold:
                changed += cnt
                if collect_errors:
                    fps[(key, out, rec["next_key"])] += cnt
    return 100.0 * fixed / typos, 100.0 * changed / clean, fixed, typos, changed, clean, fps, fns


def make_channel(
    sigma: float = 0.5,
    twin: float = 0.03,
    vowel: float = 0.02,
    vowel_swap: float = 0.08,
    emp_blend: float = 0.4,
) -> pb_mod.Channel:
    pb_mod.Channel.VOWEL = vowel
    pb_mod.Channel.VOWEL_SWAP = vowel_swap
    return pb_mod.Channel(sigma, 6, twin, 1, True, emp_blend=emp_blend)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_cache = sub.add_parser("cache", help="Build dev_cache.json on GPU/MPS (one-time)")
    p_cache.add_argument("run", help="Checkpoint name under $BLURT_KEYBOARD_WORK/runs/")
    p_cache.add_argument("--out", type=Path, default=WORK / "dev_cache.json")

    p_eval = sub.add_parser("eval", help="Instant CPU evaluation on dev_cache.json")
    p_eval.add_argument("--cache", type=Path, default=WORK / "dev_cache.json")
    p_eval.add_argument("--errors", type=int, default=15, help="Top FPs and missed typos to print")
    p_eval.add_argument("--config-json", type=Path, help="Optional JSON overrides for RuleConfig")

    p_tune = sub.add_parser("tune", help="Coordinate-ascent rule hillclimb on dev_cache.json")
    p_tune.add_argument("--cache", type=Path, default=WORK / "dev_cache.json")
    p_tune.add_argument("--cap", type=float, default=0.048, help="Max allowed % correct changed")
    p_tune.add_argument("--rounds", type=int, default=2)
    p_tune.add_argument("--out-json", type=Path, help="Write winning RuleConfig JSON")

    args = parser.parse_args()
    if args.cmd == "cache":
        build_cache(args.run, args.out)
        return

    ranks, _ = load_lexicon()
    pb_mod.REAL.clear()
    pb_mod.REAL.update(ranks)
    fixed_map = {pb_mod.bare(w): w for w in pb_mod.CONTRACTIONS.split()}
    with args.cache.open("r", encoding="utf-8") as f:
        data = json.load(f)
    records, other = data["records"], data["other"]
    prepare_records(records)
    channel = make_channel()

    if args.cmd == "eval":
        cfg = RuleConfig(**(json.loads(args.config_json.read_text()) if args.config_json else {}))
        t0 = time.time()
        tf, cc, fx, ty, chg, cl, fps, fns = evaluate(
            records, other, channel, cfg, ranks, fixed_map, collect_errors=args.errors > 0
        )
        print(
            f"dev: typos={tf:.2f}% ({fx}/{ty})  changed={cc:.3f}% ({chg}/{cl})  [{time.time() - t0:.2f}s]"
        )
        if args.errors > 0:
            print(f"\nTop {args.errors} false positives:")
            for (k, o, nk), c in fps.most_common(args.errors):
                print(f"  {k:14} -> {o:14} (next={nk:10})  cnt={c:3}  rank={ranks.get(k)}")
            print(f"\nTop {args.errors} missed typos:")
            for (k, g, o), c in fns.most_common(args.errors):
                print(f"  {k:14} -> {g:14} (got={o:14})  cnt={c:3}  rank={ranks.get(k)}")
        return

    # Coordinate-ascent hillclimbing
    cfg = RuleConfig()

    def obj(t: float, c: float) -> float:
        return t - max(0.0, c - args.cap) * 500.0 - max(0.0, c - (args.cap - 0.005)) * 30.0

    best_tf, best_cc, *_ = evaluate(records, other, channel, cfg, ranks, fixed_map)
    best_sc = obj(best_tf, best_cc)
    print(f"start: typos={best_tf:.2f}%  changed={best_cc:.3f}%  obj={best_sc:.3f}", flush=True)

    grid: list[tuple[str, list[Any]]] = [
        ("w_hint", [0.25, 0.3, 0.35, 0.45]),
        ("w_plain", [0.25, 0.3, 0.35, 0.45]),
        ("gate", [1.2, 1.5, 1.8, 2.2, 2.6]),
        ("gate_short", [1.5, 1.8, 2.2, 2.6, 3.0]),
        ("stranger", [-0.6, -0.4, 0.0, 0.3]),
        ("stranger_short", [-0.4, -0.2, 0.0, 0.3]),
        ("lax", [-4.5, -4.0, -3.5, -3.0]),
        ("name_gate", [0.0, 0.5, 1.0, 1.5]),
        ("name_lax", [-3.5, -3.0, -2.5, -2.0]),
        ("name_rare_gate", [1.0, 1.5, 2.5, 4.0]),
        ("doubt", [2.0, 2.5, 3.5]),
        ("rare", [15_000, 25_000]),
        ("inflect_rank", [5_000, 10_000, 20_000]),
        ("rank_prior", [0.1, 0.15, 0.2, 0.25]),
        ("unlisted_edit2", [-1.0, -0.5, 0.0]),
        ("first_diff_pen", [0.0, 0.4, 0.8]),
        ("lb_w_ch", [0.6, 0.8, 1.0]),
        ("lb_w_hint", [0.5, 0.65, 0.8]),
        ("lb_w_plain", [0.4, 0.5, 0.65]),
        ("lb_lead", [1.6, 2.0, 2.4, 2.8, 3.2]),
        ("lb_short", [2.5, 3.0, 3.5, 4.5]),
        ("lb_conf", [1.6, 2.0, 2.5, 3.0, 3.5]),
        ("lb_apos_lead", [0.3, 0.5, 0.8]),
    ]
    for rnd in range(args.rounds):
        improved = False
        for name, vals in grid:
            cur = getattr(cfg, name)
            for v in vals:
                if v == cur:
                    continue
                cand = replace(cfg, **{name: v})
                tf, cc, *_ = evaluate(records, other, channel, cand, ranks, fixed_map)
                sc = obj(tf, cc)
                if sc > best_sc + 1e-4:
                    best_sc, best_tf, best_cc, cfg = sc, tf, cc, cand
                    cur = v
                    improved = True
                    print(
                        f"  [r{rnd}] {name}={v!r:8} -> typos={tf:.2f}% changed={cc:.3f}% obj={sc:.3f}",
                        flush=True,
                    )
        if not improved:
            break
    print(f"best:  typos={best_tf:.2f}%  changed={best_cc:.3f}%")
    print(json.dumps(asdict(cfg), indent=2))
    if args.out_json:
        args.out_json.write_text(json.dumps(asdict(cfg), indent=2) + "\n")


if __name__ == "__main__":
    main()
