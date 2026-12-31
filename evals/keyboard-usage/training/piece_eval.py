"""Unified, leak-free evaluation harness for NextPiece checkpoints and Core ML bundles.

Evaluates any PyTorch checkpoint (or compiled `.mlmodelc` bundle) across five complementary
axes without leaking held-out test folds during development:

  1. Intrinsic LM & calibration (`scratch/validation.txt`, `scratch/bst_val.txt`; or
     `scratch/test.txt` with `--split test`): next-word CE/perplexity, top-1/top-3,
     2-letter prefix completion, 1-slip recovery, and top-1 Expected Calibration Error.
  2. Auri iPhone Keyboard Benchmark 2026 (90 typing cases: 50 correction, 20 completion,
     20 next-word -> weighted /75 score + missed cases), mirroring AuriBenchmarkTests.swift.
  3. Phrase regression suite (`evals/keyboard-usage/phrases.json`, `dev` 30 or `test` 60)
     across joined, boundary, typos, context, lookback, and clean groups.
  4. Stratified `MostLime/typing37k-clean` replay (`dev` by default; `test` only with
     `--split test`) with 95% Wilson CIs, edit/length/OOV/cap/apostrophe slices, and top
     false positives & missed typos.
  5. Optional FP32-vs-Core ML quantization drift (`--coreml PATH`) across plain, prefix,
     and slip prompts: top-1/top-3 agreement, mean/p95 KL divergence, top-20 max gap, bytes.

Usage (from evals/keyboard-usage/training with PYTHONPATH=../benchmarks):
  python3 piece_eval.py soup_i7_e --coreml ../../../../App/BlurtiOS/BlurtKeyboard/NextWord/nextpiece.mlmodelc
  python3 piece_eval.py my_run --fast                     # intrinsic + Auri + phrases (~15s)
  python3 piece_eval.py my_run --split test --json out.json
"""

from __future__ import annotations

import argparse
import json
import math
import random
import time
from collections import Counter
from pathlib import Path
from typing import Any

import numpy as np
import torch

import piece_bench as pb_mod
import public_benchmarks as bench
from nextword_model import REPO, WORK
from piece_model import KNOWN, LETTERS, START, PieceModel, Pieces, code, typo

# Exact 90 typing cases from App/BlurtiOS/BlurtiOSTests/AuriBenchmarkTests.swift.
AURI_CORRECTIONS: list[tuple[str, str]] = [
    ("teh", "the"),
    ("adn", "and"),
    ("thsi", "this"),
    ("hte", "the"),
    ("becuase", "because"),
    ("recieve", "receive"),
    ("seperate", "separate"),
    ("definately", "definitely"),
    ("tommorow", "tomorrow"),
    ("adress", "address"),
    ("accomodate", "accommodate"),
    ("occured", "occurred"),
    ("goverment", "government"),
    ("wierd", "weird"),
    ("untill", "until"),
    ("freind", "friend"),
    ("acheive", "achieve"),
    ("enviroment", "environment"),
    ("begining", "beginning"),
    ("embarass", "embarrass"),
    ("neccessary", "necessary"),
    ("recomend", "recommend"),
    ("writting", "writing"),
    ("succesful", "successful"),
    ("calender", "calendar"),
    ("apparant", "apparent"),
    ("arguement", "argument"),
    ("comming", "coming"),
    ("concious", "conscious"),
    ("existance", "existence"),
    ("foriegn", "foreign"),
    ("grammer", "grammar"),
    ("independant", "independent"),
    ("ocassion", "occasion"),
    ("relevent", "relevant"),
    ("the", "the"),
    ("and", "and"),
    ("this", "this"),
    ("because", "because"),
    ("receive", "receive"),
    ("separate", "separate"),
    ("definitely", "definitely"),
    ("tomorrow", "tomorrow"),
    ("address", "address"),
    ("keyboard", "keyboard"),
    ("message", "message"),
    ("station", "station"),
    ("morning", "morning"),
    ("accurate", "accurate"),
    ("context", "context"),
]

AURI_COMPLETIONS: list[tuple[str, str]] = [
    ("see you tomorr", "tomorrow"),
    ("only becau", "because"),
    ("the keyb", "keyboard"),
    ("send a mess", "message"),
    ("stay accu", "accurate"),
    ("word pred", "prediction"),
    ("the stat", "station"),
    ("good morn", "morning"),
    ("task comp", "complete"),
    ("auto corre", "correction"),
    ("English lang", "language"),
    ("a diffe", "different"),
    ("very impor", "important"),
    ("please remem", "remember"),
    ("work toget", "together"),
    ("say somet", "something"),
    ("user exper", "experience"),
    ("now avail", "available"),
    ("software devel", "developer"),
    ("the quic", "quick"),
]

AURI_NEXT_WORDS: list[tuple[str, str]] = [
    ("thank", "you"),
    ("how are", "you"),
    ("see you", "soon"),
    ("good", "morning"),
    ("happy", "birthday"),
    ("I love", "you"),
    ("what are", "you"),
    ("have a", "good"),
    ("talk to you", "later"),
    ("let me", "know"),
    ("I do not", "know"),
    ("nice to", "meet"),
    ("once upon a", "time"),
    ("as soon as", "possible"),
    ("the quick brown", "fox"),
    ("please let me", "know"),
    ("can you", "help"),
    ("where are", "you"),
    ("peanut butter and", "jelly"),
    ("salt and", "pepper"),
]


def shipped_rule_kwargs(cfg: pb_mod.RuleConfig) -> dict[str, Any]:
    """Keyword arguments to `piece_bench.replay` matching `KeyboardSuggestions.Rule`."""
    return {
        "margin": 7.0,
        "show": 0.0,
        "sure": -1.0,
        "lead": cfg.mark,
        "far": 2,
        "split": 4.5,
        "look": 4,
        "fluent": -5.0,
        "back": cfg.lb_lead if cfg.lb_on else None,
        "reach": 1,
        "short": cfg.lb_short,
        "weight": 1.0,
        "mix": 0.5,
        "gate": cfg.gate,
        "stranger": cfg.stranger,
        "lax": cfg.lax,
        "long": cfg.long,
        "longer": cfg.longer,
        "cap": True,
        "doubt": cfg.doubt,
        "rare": cfg.rare,
        "hint_w": cfg.w_hint,
        "plain_w": cfg.w_plain,
        "gate_short": cfg.gate_short,
        "gate_conf": cfg.gate_conf,
        "stranger_short": cfg.stranger_short,
        "rank_prior": cfg.rank_prior,
        "unlisted_edit2": cfg.unlisted_edit2,
        "first_diff": cfg.first_diff_pen,
        "inflect_rank": cfg.inflect_rank,
        "ext_doubt_rank": cfg.ext_doubt_rank,
        "ext_doubt_ratio": cfg.ext_doubt_ratio,
        "mark_listed_margin": cfg.mark_listed_margin,
        "tried_k": 10,
        "back_ch_w": cfg.lb_w_ch,
        "back_hint_w": cfg.lb_w_hint,
        "back_plain_w": cfg.lb_w_plain,
        "back_apos": cfg.lb_apos_lead,
        "back_conf": cfg.lb_conf,
        "back_unlisted": cfg.lb_unlisted,
        "back_first_diff": cfg.lb_first_diff,
        "back_min_next_gain": cfg.lb_min_next_gain,
        "name_gate": cfg.name_gate,
        "name_lax": cfg.name_lax,
        "name_rare_gate": cfg.name_rare_gate,
        "name_fluent": cfg.name_fluent,
    }


def configure_shipped_channel(
    ranks: dict[str, int],
    *,
    sigma: float = 0.5,
    twin: float = 0.03,
    vowel: float = 0.012,
    vowel_swap: float = 0.08,
    emp_blend: float = 0.65,
) -> pb_mod.Channel:
    """Configure global tables and Channel to match `NextPiece.swift` + `TypingChannel`."""
    pb_mod.REAL.clear()
    pb_mod.REAL.update(ranks)
    pb_mod.FIXED.clear()
    pb_mod.FIXED.update({pb_mod.bare(w): w for w in pb_mod.CONTRACTIONS.split()})
    pb_mod.Channel.OMIT = 0.018
    pb_mod.Channel.OMIT_FIRST = 0.016
    pb_mod.Channel.ADD = 0.005
    pb_mod.Channel.ADJ_ADD = 0.05
    pb_mod.Channel.DOUBLE = 0.006
    pb_mod.Channel.SWAP = 0.055
    pb_mod.Channel.SLIDE = 0.020
    pb_mod.Channel.PHONETIC_P = 0.03
    pb_mod.Channel.STRAY = 0.006
    pb_mod.Channel.VOWEL = vowel
    pb_mod.Channel.VOWEL_SWAP = vowel_swap
    return pb_mod.Channel(sigma, 12, twin, 2, True, emp_blend=emp_blend, ranks=ranks)


def _ece(confidences: list[float], correct: list[int], bins: int = 10) -> float:
    """10-bin Expected Calibration Error over top-1 predicted probabilities."""
    if not confidences:
        return 0.0
    total = len(confidences)
    err = 0.0
    for b in range(bins):
        lo, hi = b / bins, (b + 1) / bins
        idx = [
            i
            for i, c in enumerate(confidences)
            if (lo <= c <= hi if b == bins - 1 else lo <= c < hi)
        ]
        if not idx:
            continue
        acc = sum(correct[i] for i in idx) / len(idx)
        conf = sum(confidences[i] for i in idx) / len(idx)
        err += (len(idx) / total) * abs(acc - conf)
    return err


def eval_intrinsic(
    engine: pb_mod.Engine, lines: list[str], *, max_lines: int = 1200
) -> dict[str, float]:
    """Held-out LM top-1/top-3, cross-entropy, perplexity, and calibration ECE."""
    sample_lines = lines[:max_lines]
    pieces = engine.pieces
    length = engine.length
    rng = random.Random(7)
    contexts: list[list[int]] = []
    gold: list[str] = []
    for line, found in zip(sample_lines, pieces.core.encode_batch(sample_lines), strict=True):
        ids = [START] + found.ids
        for (start, _, word), text in zip(pieces.words(found.ids), line.split(), strict=True):
            if word != text:
                continue
            if start and word in KNOWN:
                contexts.append(ids[: start + 1][-length:])
                gold.append(word)
    result: dict[str, float] = {"n": float(len(gold))}
    tests: dict[str, list[str | None]] = {
        "": ["" for _ in gold],
        "two_": [w[:2] if len(w) > 2 else None for w in gold],
        "slip_": [typo(w, rng) if len(w) > 3 else None for w in gold],
    }
    for name, hints in tests.items():
        use = [i for i, h in enumerate(hints) if h is not None]
        ctxs = [contexts[i] for i in use]
        use_hints = [hints[i] or "" for i in use]
        found_words = engine.suggest(ctxs, use_hints, keep=3)
        top1_hits: list[int] = []
        top1_confs: list[float] = []
        top3_hits = 0
        for i, words in zip(use, found_words, strict=True):
            hit1 = int(bool(words) and words[0][1] == gold[i])
            top1_hits.append(hit1)
            top1_confs.append(math.exp(words[0][0]) if words else 0.0)
            if any(w == gold[i] for _, w in words):
                top3_hits += 1
        result[name + "top1"] = sum(top1_hits) / max(1, len(use))
        result[name + "top3"] = top3_hits / max(1, len(use))
        if name == "":
            result["ece"] = _ece(top1_confs, top1_hits)
        ce_jobs = [(contexts[i], engine.enc_word(gold[i]), hints[i] or "") for i in use]
        lps = engine.score_jobs(ce_jobs)
        finite = [-lp for lp in lps if math.isfinite(lp)]
        mean_ce = sum(finite) / max(1, len(finite))
        result[name + "ce"] = mean_ce
        if name == "":
            result["ppl"] = math.exp(min(mean_ce, 20.0))
    return result


def eval_auri(
    engine: pb_mod.Engine, channel: pb_mod.Channel, cfg: pb_mod.RuleConfig
) -> dict[str, Any]:
    """Python mirror of AuriBenchmarkTests.swift (50 correction + 20 completion + 20 next-word)."""
    kwargs = shipped_rule_kwargs(cfg)
    # 1. Auto-correction (50 cases)
    corr_phrases = [typed for typed, _ in AURI_CORRECTIONS]
    corr_done = pb_mod.replay(engine, corr_phrases, channel=channel, **kwargs)
    corr_misses: list[dict[str, str]] = []
    for (typed_w, want), typist in zip(AURI_CORRECTIONS, corr_done, strict=True):
        got = typist.field.strip().lower().replace("’", "'")
        if got != want:
            corr_misses.append({"typed": typed_w, "want": want, "got": got})

    # 2. Completion (20 cases): type prefix, inspect bar choices before Space
    comp_phrases = [typed for typed, _ in AURI_COMPLETIONS]
    comp_done = pb_mod.replay(engine, comp_phrases, channel=channel, **kwargs)
    comp_misses: list[dict[str, Any]] = []
    for (typed_p, want), typist in zip(AURI_COMPLETIONS, comp_done, strict=True):
        shown = [c.lower().replace("’", "'") for c in typist.choices]
        if want not in shown:
            comp_misses.append({"typed": typed_p, "want": want, "bar": shown})

    # 3. Next-word prediction (20 cases): after Space, top 3 real words
    next_phrases = [typed + " " for typed, _ in AURI_NEXT_WORDS]
    next_ctxs = [engine.read(p) for p in next_phrases]
    next_found = engine.suggest(next_ctxs, [""] * len(next_ctxs), keep=6)
    next_misses: list[dict[str, Any]] = []
    for (typed_p, want), words in zip(AURI_NEXT_WORDS, next_found, strict=True):
        bar = [w for _, w in words if w in pb_mod.REAL][:3]
        if want not in bar:
            next_misses.append({"typed": typed_p, "want": want, "bar": bar})

    corr_ok = len(AURI_CORRECTIONS) - len(corr_misses)
    comp_ok = len(AURI_COMPLETIONS) - len(comp_misses)
    next_ok = len(AURI_NEXT_WORDS) - len(next_misses)
    weighted = 40.0 * (corr_ok / 50.0) + 20.0 * (comp_ok / 20.0) + 15.0 * (next_ok / 20.0)
    return {
        "score_75": weighted,
        "correction": corr_ok,
        "completion": comp_ok,
        "next_word": next_ok,
        "corr_misses": corr_misses,
        "comp_misses": comp_misses,
        "next_misses": next_misses,
    }


def eval_phrases(
    engine: pb_mod.Engine,
    channel: pb_mod.Channel,
    cfg: pb_mod.RuleConfig,
    *,
    split: str = "dev",
) -> dict[str, Any]:
    """Replay phrases.json (`dev` 30 or `test` 60) through `piece_bench.replay`."""
    corpus = json.loads((REPO / "evals/keyboard-usage/phrases.json").read_text(encoding="utf-8"))[
        split
    ]
    phrases = [row["keys"] for row in corpus]
    done = pb_mod.replay(engine, phrases, channel=channel, **shipped_rule_kwargs(cfg))
    by_group: dict[str, dict[str, int]] = {}
    misses: list[dict[str, str]] = []
    clean_untouched = 0
    clean_total = 0
    for row, typist in zip(corpus, done, strict=True):
        group = row["group"]
        want = row["target"].replace("’", "'") + " "
        got = typist.field.replace("’", "'")
        slot = by_group.setdefault(group, {"ok": 0, "total": 0})
        slot["total"] += 1
        if got == want:
            slot["ok"] += 1
        else:
            misses.append(
                {"group": group, "keys": row["keys"], "want": want.strip(), "got": got.strip()}
            )
        if group == "clean":
            clean_total += 1
            literal = [row["keys"][: i + 1] for i, c in enumerate(row["keys"]) if c == " "] + [want]
            trace_norm = [t.replace("’", "'") for t in typist.trace]
            if trace_norm == literal:
                clean_untouched += 1
    total_ok = sum(v["ok"] for v in by_group.values())
    total_n = sum(v["total"] for v in by_group.values())
    return {
        "split": split,
        "exact": total_ok,
        "total": total_n,
        "clean_untouched": clean_untouched,
        "clean_total": clean_total,
        "by_group": by_group,
        "misses": misses,
    }


def eval_t37k(
    engine: pb_mod.Engine,
    channel: pb_mod.Channel,
    cfg: pb_mod.RuleConfig,
    ranks: dict[str, int],
    *,
    fold_name: str = "dev",
    top_errors: int = 12,
) -> dict[str, Any]:
    """Full end-to-end replay on `typing37k-clean` (`dev` or `test`) with stratified slices."""
    t37k_path = bench.fetch(bench.T37K, "data/typing37k_clean.jsonl")
    selected = [
        r
        for r in bench.rows(t37k_path)
        if r["status"] != "removed"
        and bench.fold(r["sentence_id"]) == fold_name
        and bench.replayable(r["typed_text"])
    ]
    unique_keys = sorted({r["typed_text"] for r in selected})
    done = pb_mod.replay(engine, unique_keys, channel=channel, **shipped_rule_kwargs(cfg))
    out_map = {k: t.field for k, t in zip(unique_keys, done, strict=True)}

    buckets: dict[str, dict[str, int]] = {}
    fps: Counter[tuple[str, str]] = Counter()
    fns: Counter[tuple[str, str, str]] = Counter()

    for row in selected:
        raw_words = row["typed_words"]
        typed = [bench.plain(w) for w in raw_words]
        out = bench.slots(
            typed, [bench.plain(w) for w in bench.WORD.findall(out_map[row["typed_text"]])]
        )
        count = row["count"]
        for idx, word in enumerate(typed):
            gold = {bench.plain(row["gold_words"][idx]), *map(bench.plain, row["gold_alts"][idx])}
            len_b = "len<=3" if len(word) <= 3 else "len4-6" if len(word) <= 6 else "len>=7"
            mid_cap = idx > 0 and raw_words[idx][:1].isupper()
            has_apos = "'" in word or any("'" in g for g in gold)
            in_lex = word in ranks
            if word in gold:
                chg = count * (out[idx] not in gold)
                for b in ("all", len_b, "real_word" if in_lex else "oov"):
                    bench.bump_slice(buckets, b, clean=count, changed=chg)
                if mid_cap:
                    bench.bump_slice(buckets, "mid_cap", clean=count, changed=chg)
                if has_apos:
                    bench.bump_slice(buckets, "apos", clean=count, changed=chg)
                if out[idx] not in gold:
                    fps[(word, out[idx])] += count
            else:
                fx = count * (out[idx] in gold)
                dist = min(bench.edit_distance(word, g) for g in gold)
                d_b = "edit=1" if dist == 1 else "edit=2" if dist == 2 else "edit>=3"
                for b in ("all", len_b, d_b, "real_word" if in_lex else "oov"):
                    bench.bump_slice(buckets, b, typos=count, fixed=fx)
                if mid_cap:
                    bench.bump_slice(buckets, "mid_cap", typos=count, fixed=fx)
                if has_apos:
                    bench.bump_slice(buckets, "apos", typos=count, fixed=fx)
                if out[idx] not in gold:
                    fns[(word, next(iter(gold)), out[idx])] += count

    tot = buckets["all"]
    t_rate = 100.0 * tot["fixed"] / max(1, tot["typos"])
    c_rate = 100.0 * tot["changed"] / max(1, tot["clean"])
    return {
        "fold": fold_name,
        "typos_fixed_pct": t_rate,
        "typos_ci": bench.wilson_ci(tot["fixed"], tot["typos"]),
        "correct_changed_pct": c_rate,
        "changed_ci": bench.wilson_ci(tot["changed"], tot["clean"]),
        "counts": tot,
        "slices": buckets,
        "top_fps": [[k, o, c] for (k, o), c in fps.most_common(top_errors)],
        "top_fns": [[k, g, o, c] for (k, g, o), c in fns.most_common(top_errors)],
    }


def eval_quant_drift(
    run: str, coreml_path: Path, lines: list[str], *, probes: int = 100
) -> dict[str, Any]:
    """Compare FP32 PyTorch checkpoint against compiled Core ML `.mlmodelc` on held-out prompts."""
    import coremltools as ct

    checkpoint = Path(run) if Path(run).exists() else WORK / "runs" / run
    model = PieceModel.from_pretrained(checkpoint).eval()
    pieces = Pieces()
    compiled = ct.models.CompiledMLModel(str(coreml_path), compute_units=ct.ComputeUnit.CPU_ONLY)
    rng = random.Random(13)
    items: list[tuple[list[int], str]] = []
    for line in lines[:400]:
        enc = pieces.core.encode(line).ids
        ids = [START] + enc
        for start, _, word in pieces.words(enc):
            if start and word in KNOWN and len(word) >= 4:
                ctx = ids[: start + 1][-model.config.context :]
                items.append((ctx, ""))
                items.append((ctx, word[:2]))
                items.append((ctx, typo(word, rng)))
                if len(items) >= probes * 3:
                    break
        if len(items) >= probes * 3:
            break

    kls: list[float] = []
    gaps: list[float] = []
    top1_same = 0
    top3_same = 0
    n_ctx = model.config.context
    for ctx, hint in items:
        ids_arr = np.zeros((1, n_ctx), dtype=np.int32)
        ids_arr[0, : len(ctx)] = ctx
        let_arr = np.zeros((1, n_ctx, LETTERS), dtype=np.int32)
        if hint:
            let_arr[0, len(ctx) - 1, :] = code(hint)
        last = np.array([len(ctx) - 1], dtype=np.int32)
        got = compiled.predict({"ids": ids_arr, "letters": let_arr, "last": last})["scores"][
            0
        ].astype(np.float64)
        with torch.no_grad():
            want = (
                torch.log_softmax(
                    model(
                        torch.from_numpy(ids_arr).long(),
                        letters=torch.from_numpy(let_arr).long(),
                    ).logits[0, len(ctx) - 1],
                    -1,
                )
                .numpy()
                .astype(np.float64)
            )
        p = np.exp(want)
        kls.append(float(np.sum(p * (want - got))))
        top20 = np.argsort(-want)[:20]
        gaps.append(float(np.abs(got[top20] - want[top20]).max()))
        top1_same += int(got.argmax() == want.argmax())
        top3_same += int(list(np.argsort(-got)[:3]) == list(np.argsort(-want)[:3]))

    bundle_bytes = sum(f.stat().st_size for f in coreml_path.rglob("*") if f.is_file())
    kls_sorted = sorted(kls)
    p95_kl = (
        kls_sorted[min(len(kls_sorted) - 1, int(0.95 * len(kls_sorted)))] if kls_sorted else 0.0
    )
    return {
        "probes": len(items),
        "top1_agree": top1_same / max(1, len(items)),
        "top3_agree": top3_same / max(1, len(items)),
        "mean_kl": float(np.mean(kls)) if kls else 0.0,
        "p95_kl": p95_kl,
        "mean_top20_maxdiff": float(np.mean(gaps)) if gaps else 0.0,
        "bundle_bytes": bundle_bytes,
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run", help="Checkpoint name under $WORK/runs/ or path to .mlmodelc")
    parser.add_argument("--split", choices=["dev", "test"], default="dev")
    parser.add_argument(
        "--fast", action="store_true", help="Skip full t37k replay (LM + Auri + phrases only)"
    )
    parser.add_argument(
        "--coreml", type=Path, help="Compiled .mlmodelc path to measure quantization drift"
    )
    parser.add_argument("--config-json", type=Path, help="Optional JSON overrides for RuleConfig")
    parser.add_argument("--json", type=Path, help="Write full structured report JSON")
    args = parser.parse_args()

    t0 = time.time()
    ranks, _ = pb_mod.load_shipped_lexicon()
    channel = configure_shipped_channel(ranks)
    cfg = pb_mod.RuleConfig(
        **(json.loads(args.config_json.read_text(encoding="utf-8")) if args.config_json else {})
    )
    engine = pb_mod.Engine(args.run)

    report: dict[str, Any] = {"run": args.run, "split": args.split}

    # 1. Intrinsic LM & Calibration
    val_file = "scratch/test.txt" if args.split == "test" else "scratch/validation.txt"
    val_lines = (WORK / val_file).read_text(encoding="utf-8").splitlines()
    intrinsic = eval_intrinsic(engine, val_lines)
    report["intrinsic"] = intrinsic
    print(
        f"[LM {val_file}]  n={int(intrinsic['n'])}  "
        f"top1={100 * intrinsic['top1']:.2f}%  top3={100 * intrinsic['top3']:.2f}%  "
        f"two={100 * intrinsic['two_top1']:.2f}%/{100 * intrinsic['two_top3']:.2f}%  "
        f"slip={100 * intrinsic['slip_top1']:.2f}%/{100 * intrinsic['slip_top3']:.2f}%  "
        f"ce={intrinsic['ce']:.4f} (ppl={intrinsic['ppl']:.2f})  ece={intrinsic['ece']:.4f}",
        flush=True,
    )
    if args.split == "dev" and (WORK / "scratch/bst_val.txt").exists():
        bst_lines = (WORK / "scratch/bst_val.txt").read_text(encoding="utf-8").splitlines()
        bst = eval_intrinsic(engine, bst_lines, max_lines=1000)
        report["bst_val"] = bst
        print(
            f"[LM bst_val]     n={int(bst['n'])}  "
            f"top1={100 * bst['top1']:.2f}%  top3={100 * bst['top3']:.2f}%  "
            f"two={100 * bst['two_top1']:.2f}%/{100 * bst['two_top3']:.2f}%  "
            f"slip={100 * bst['slip_top1']:.2f}%/{100 * bst['slip_top3']:.2f}%  "
            f"ce={bst['ce']:.4f}  ece={bst['ece']:.4f}",
            flush=True,
        )

    # 2. Auri 90-case Typing Benchmark
    auri = eval_auri(engine, channel, cfg)
    report["auri"] = auri
    print(
        f"[Auri]           {auri['score_75']:.2f}/75  "
        f"corr={auri['correction']}/50  comp={auri['completion']}/20  next={auri['next_word']}/20",
        flush=True,
    )
    for label, key in (("corr", "corr_misses"), ("comp", "comp_misses"), ("next", "next_misses")):
        if auri[key]:
            print(f"  Auri {label} misses: {auri[key]}", flush=True)

    # 3. phrases.json
    ph = eval_phrases(engine, channel, cfg, split=args.split)
    report["phrases"] = ph
    grp_str = "  ".join(f"{g}={v['ok']}/{v['total']}" for g, v in ph["by_group"].items())
    print(
        f"[Phrases {args.split}]   {ph['exact']}/{ph['total']}  "
        f"clean_untouched={ph['clean_untouched']}/{ph['clean_total']}  ({grp_str})",
        flush=True,
    )
    for miss in ph["misses"]:
        print(
            f"  phrase miss [{miss['group']}]: {miss['keys']!r} -> got {miss['got']!r}, want {miss['want']!r}"
        )

    # 4. Stratified typing37k
    if not args.fast:
        t37k = eval_t37k(engine, channel, cfg, ranks, fold_name=args.split)
        report["t37k"] = t37k
        c = t37k["counts"]
        lo_t, hi_t = t37k["typos_ci"]
        lo_c, hi_c = t37k["changed_ci"]
        print(
            f"[t37k {args.split}]      typos={t37k['typos_fixed_pct']:.2f}% ({c['fixed']}/{c['typos']}, 95%CI [{lo_t:.2f},{hi_t:.2f}])  "
            f"changed={t37k['correct_changed_pct']:.3f}% ({c['changed']}/{c['clean']}, 95%CI [{lo_c:.3f},{hi_c:.3f}])",
            flush=True,
        )
        for sl in (
            "edit=1",
            "edit=2",
            "edit>=3",
            "len<=3",
            "len4-6",
            "len>=7",
            "oov",
            "real_word",
            "mid_cap",
            "apos",
        ):
            b = t37k["slices"].get(sl)
            if not b:
                continue
            t_s = (
                f"{100 * b['fixed'] / b['typos']:5.2f}% ({b['fixed']}/{b['typos']})"
                if b["typos"]
                else "n/a"
            )
            c_s = (
                f"{100 * b['changed'] / b['clean']:5.3f}% ({b['changed']}/{b['clean']})"
                if b["clean"]
                else "n/a"
            )
            print(f"  slice [{sl:9}]  typos {t_s:20}  changed {c_s}")
        print("  top FPs:", t37k["top_fps"][:8])
        print("  top FNs:", t37k["top_fns"][:8])

    # 5. Quantization Drift
    if args.coreml:
        drift = eval_quant_drift(args.run, args.coreml, val_lines)
        report["quant_drift"] = drift
        print(
            f"[Quant drift]    probes={drift['probes']}  top1={100 * drift['top1_agree']:.1f}%  "
            f"top3={100 * drift['top3_agree']:.1f}%  mean_kl={drift['mean_kl']:.5f}  "
            f"p95_kl={drift['p95_kl']:.5f}  max20={drift['mean_top20_maxdiff']:.4f}  "
            f"bytes={drift['bundle_bytes']:,}",
            flush=True,
        )

    print(f"Done in {time.time() - t0:.1f}s")
    if args.json:
        args.json.parent.mkdir(parents=True, exist_ok=True)
        args.json.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
