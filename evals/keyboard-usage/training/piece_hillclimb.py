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
import json
import math
import re
import time
from collections import Counter
from dataclasses import asdict, replace
from pathlib import Path
from typing import Any

import piece_bench as pb_mod
import public_benchmarks as bench
from nextword_model import SHIPPED, WORK
from piece_bench import RuleConfig
from piece_model import KNOWN

WORD_RE = re.compile(r"[^\W\d_]+(?:['’][^\W\d_]+)*")


def load_lexicon() -> tuple[dict[str, int], set[str]]:
    lex_words = (SHIPPED / "lexicon.txt").read_text().splitlines()
    known = set((SHIPPED / "words.txt").read_text().splitlines()[1:])
    ranks = {word: idx for idx, word in enumerate(lex_words)}
    for word in sorted(known):
        ranks.setdefault(word, len(ranks))
    return ranks, known


def build_cache(run: str, cache_path: Path) -> None:
    """One-time GPU/MPS pass over typing37k's dev fold; writes `cache_path`."""
    t0 = time.time()
    ranks, _ = load_lexicon()
    pb_mod.REAL.clear()
    pb_mod.REAL.update(ranks)
    real = set(ranks)
    base_ch = pb_mod.Channel(0.5, 16, 0.03, 2, True, ranks=ranks)
    engine = pb_mod.Engine(run)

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
                    "ctx_ids": engine.read(prior),
                    "sentence_start": sentence_start,
                    "ok": ok,
                    "gold": gold,
                    "count": row["count"],
                    "next_key": next_key,
                    "is_typo": key not in gold,
                }
            )

    elig = [i for i, p in enumerate(positions) if p["ok"] and len(p["key"]) >= 2]
    found_all = engine.suggest(
        [positions[i]["ctx_ids"] for i in elig],
        [positions[i]["key"] for i in elig],
        keep=6,
    )
    jobs: list[tuple[list[int], list[int], str]] = []
    job_key_to_idx: dict[tuple[tuple[int, ...], tuple[int, ...], str], int] = {}

    def add_job(ctx: list[int], word: str, hint: str) -> int:
        p = engine.enc_word(word)
        k = (tuple(ctx), tuple(p), hint)
        idx = job_key_to_idx.get(k)
        if idx is None:
            idx = len(jobs)
            job_key_to_idx[k] = idx
            jobs.append((ctx, p, hint))
        return idx

    pos_records: list[dict[str, Any]] = []
    for pos_i, beam_words in zip(elig, found_all, strict=True):
        p = positions[pos_i]
        key = p["key"]
        ctx = p["ctx_ids"]
        beam_real = [(sc, w) for sc, w in beam_words if w in real]
        n1 = base_ch.one_edit(key)
        allow2 = len(key) >= 5 or (len(key) == 4 and key not in real)
        n2 = base_ch.two_edit(key) if allow2 else []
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
                next_plain_j[w] = add_job((ctx + engine.enc_word(w))[-engine.length :], nk, "")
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

    scores = engine.score_jobs(jobs)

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
    plain_map, hint_map, ed_map = rec["plain"], rec["hinted"], rec["edits"]
    cands = [
        (w, h, plain_map[w], ed_map[w])
        for w, h in hint_map.items()
        if w != key and w not in forbidden and w in ranks
    ]
    picked = pb_mod.pick_weighed(
        key,
        cands,
        own_hint=hint_map[key],
        own_plain=plain_map[key],
        channel=channel,
        cfg=cfg,
        ranks=ranks,
        forbidden=forbidden,
        name=name,
        in_lex=in_lex,
        inflected=inflected,
        listed=listed,
        place=place,
        reach=reach,
    )
    pred0_score = rec["beam"][0][0] if rec["beam"] else -math.inf
    if picked is None or pb_mod.is_fragment(
        key,
        picked[1],
        rec["pred0"],
        is_known=key in KNOWN,
        prediction_score=pred0_score,
    ):
        return key
    return picked[1]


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

        if name:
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
        elif key in fixed_map:
            out = "in" if pb_mod.im_override(key, plain_map) else fixed_map[key]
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
            if marked_w is not None and not pb_mod.valid_marked(
                marked_w,
                key,
                has_context=rec["has_context"],
                plain_word=plain_map[marked_w],
                plain_key=plain_map[key],
                key_rank=ranks.get(key, 999_999),
                listed_margin=cfg.mark_listed_margin,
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
            and (rec["next_key"] in ranks or out != key)
            and not (out == key and inflected)
            and (out == key or cfg.lb_on_corrected)
            and (
                raw.islower()
                or rec["sentence_start"]
                or (cfg.lb_on_name and not listed and not key.endswith("'s"))
            )
        ):
            np_map = rec["next_plain"]
            if out in np_map and out in hint_map:
                confs = pb_mod.CONFUSIONS.get(key, set()) | pb_mod.CONFUSIONS.get(out, set())
                lb_cands = [
                    (w, hint_map[w], plain_map[w], np_s)
                    for w, np_s in np_map.items()
                    if w != out
                    and w in hint_map
                    and w not in forbidden
                    and w in ranks
                    and (ed_map.get(w, 9) <= 1 or w in confs)
                ]
                picked_lb = pb_mod.pick_lookback(
                    key,
                    out,
                    (hint_map[out], plain_map[out], np_map[out]),
                    lb_cands,
                    channel=channel,
                    w_ch=cfg.lb_w_ch,
                    w_hint=cfg.lb_w_hint,
                    w_plain=cfg.lb_w_plain,
                    w_next=cfg.lb_w_next,
                    lead=cfg.lb_lead,
                    short_lead=cfg.lb_short,
                    conf_lead=cfg.lb_conf,
                    apos_lead=cfg.lb_apos_lead,
                    key_listed=listed,
                    unlisted_lead=cfg.lb_unlisted,
                    first_diff_pen=cfg.lb_first_diff,
                    min_next_gain=cfg.lb_min_next_gain,
                )
                if picked_lb is not None:
                    out = picked_lb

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
    ranks: dict[str, int] | None = None,
    *,
    sigma: float = 0.5,
    twin: float = 0.03,
    vowel: float = 0.012,
    vowel_swap: float = 0.08,
    emp_blend: float = 0.65,
) -> pb_mod.Channel:
    pb_mod.Channel.VOWEL = vowel
    pb_mod.Channel.VOWEL_SWAP = vowel_swap
    return pb_mod.Channel(sigma, 12, twin, 1, True, emp_blend=emp_blend, ranks=ranks)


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
    p_tune.add_argument(
        "--tune-channel",
        action="store_true",
        help="Also coordinate-ascent over TypingChannel parameters (sigma, twin, vowel, emp_blend)",
    )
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
    ch_params = {
        "sigma": 0.5,
        "twin": 0.03,
        "vowel": 0.012,
        "vowel_swap": 0.08,
        "emp_blend": 0.65,
    }
    channel = make_channel(ranks, **ch_params)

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
    ch_grid: list[tuple[str, list[float]]] = [
        ("sigma", [0.42, 0.46, 0.50, 0.54, 0.58]),
        ("twin", [0.02, 0.03, 0.04, 0.05]),
        ("vowel", [0.015, 0.02, 0.03]),
        ("vowel_swap", [0.06, 0.08, 0.10]),
        ("emp_blend", [0.25, 0.35, 0.40, 0.50, 0.60]),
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
        if args.tune_channel:
            for cname, cvals in ch_grid:
                cur_c = ch_params[cname]
                for cv in cvals:
                    if cv == cur_c:
                        continue
                    trial = {**ch_params, cname: cv}
                    cand_ch = make_channel(ranks, **trial)
                    tf, cc, *_ = evaluate(records, other, cand_ch, cfg, ranks, fixed_map)
                    sc = obj(tf, cc)
                    if sc > best_sc + 1e-4:
                        best_sc, best_tf, best_cc = sc, tf, cc
                        ch_params = trial
                        channel = cand_ch
                        cur_c = cv
                        improved = True
                        print(
                            f"  [r{rnd}] ch.{cname}={cv!r:6} -> typos={tf:.2f}% changed={cc:.3f}% obj={sc:.3f}",
                            flush=True,
                        )
        if not improved:
            break
    print(f"best:  typos={best_tf:.2f}%  changed={best_cc:.3f}%")
    if args.tune_channel:
        print("channel:", json.dumps(ch_params))
    print(json.dumps(asdict(cfg), indent=2))
    if args.out_json:
        args.out_json.write_text(json.dumps(asdict(cfg), indent=2) + "\n")


if __name__ == "__main__":
    main()
