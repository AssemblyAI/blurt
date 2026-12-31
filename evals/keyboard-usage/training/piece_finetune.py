"""Multi-task, KL-anchored, contrastive fine-tuning and weight-souping for NextPiece.

Trains from an existing `PieceModel` checkpoint on Apple Silicon MPS / CUDA using:
  1. Multi-domain clean sequences (`p-soda`, `p-web-edu`, `p-msc`, `p-persona`, `p-bst`)
     with explicit 4-mode hint curriculum: plain next-word LM, clean prefix completion
     (biased toward practical 2-5 char prefixes), realistic 1- & 2-edit slips, and clean
     identity verification.
  2. Real human phone-typed sentence pairs (`t37k_train_pairs.json`, strictly `typing37k`'s
     train fold — zero dev/test overlap) with a direct contrastive typo-vs-gold margin loss
     that upweights real-word typos (`to`/`too`, `in`/`on`, `form`/`from`).
  3. Frozen teacher KL-divergence anchor preventing catastrophic forgetting of rare words
     and everyday idioms while improving calibration.
  4. Cosine LR schedule + Exponential Moving Average (EMA) weights + optional STE fake
     quantization (`--qat-bits 6`).
  5. Built-in checkpoint souping (`soup`) with uniform or per-component blending.

Usage (from evals/keyboard-usage/training with PYTHONPATH=../benchmarks):
  python3 piece_finetune.py train my_run --init soup_i7_e --steps 2500 --lr 2e-4
  python3 piece_finetune.py soup out_soup soup_i7_e:0.35 my_run/ema:0.65
"""

from __future__ import annotations

import argparse
import copy
import json
import math
import random
import time
from typing import Any

import numpy as np
import torch
from datasets import load_from_disk
from torch import nn

import piece_bench as pb_mod
import piece_eval as pe_mod
from nextword_model import WORK
from piece_model import (
    LETTERS,
    START,
    Noise,
    PieceConfig,
    PieceModel,
    Pieces,
    code,
    real_typo,
    typo,
)

IGNORE = -100


def _empty_batch(batch_size: int, context: int) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    return (
        np.zeros((batch_size, context), dtype=np.int64),
        np.full((batch_size, context), IGNORE, dtype=np.int64),
        np.zeros((batch_size, context, LETTERS), dtype=np.int64),
    )


def _fill_window(
    inputs: np.ndarray,
    labels: np.ndarray,
    row: int,
    ids: list[int],
    valid_starts: list[int],
    context: int,
    p_start: float,
    rng: random.Random,
) -> tuple[int, list[int]]:
    if len(ids) <= context or rng.random() < p_start or not valid_starts:
        start, lead = 0, [START]
    else:
        start, lead = rng.choice(valid_starts), []
    piece = lead + ids[start : start + context + 1 - len(lead)]
    plen = len(piece) - 1
    inputs[row, :plen] = piece[:-1]
    for k in range(plen):
        tok = piece[k + 1]
        labels[row, k] = tok if tok != 0 else IGNORE
    return start, lead


def _pick_device() -> torch.device:
    if torch.cuda.is_available():
        return torch.device("cuda")
    if torch.backends.mps.is_available():
        return torch.device("mps")
    return torch.device("cpu")


def _fake_quant_tensor(w: torch.Tensor, bits: int) -> torch.Tensor:
    """Symmetric per-channel straight-through fake quantization for QAT."""
    qmax = (1 << (bits - 1)) - 1
    scale = w.detach().abs().amax(dim=-1, keepdim=True).clamp(min=1e-6) / qmax
    q = torch.clamp(torch.round(w / scale), -qmax, qmax) * scale
    return w + (q - w).detach()


def _forward_with_optional_qat(
    model: PieceModel,
    input_ids: torch.Tensor,
    letters: torch.Tensor,
    qat_bits: int,
) -> torch.Tensor:
    if qat_bits <= 0:
        return model(input_ids, letters=letters).logits
    # Apply STE fake quantization to embedding and linear weights during forward pass.
    saved: list[tuple[nn.Parameter, torch.Tensor]] = []
    try:
        for mod in model.modules():
            if isinstance(mod, (nn.Linear, nn.Embedding)) and mod.weight.numel() >= 2048:
                orig = mod.weight.data
                saved.append((mod.weight, orig))
                # Use autograd-preserving substitution via functional weight swap
                q = _fake_quant_tensor(mod.weight, qat_bits)
                mod.weight.data = q.detach()
        # Note: to keep exact STE gradients on the original parameters, compute grad wrt
        # quantized weights then restore originals before optimizer step.
        return model(input_ids, letters=letters).logits
    finally:
        for param, orig in saved:
            param.data = orig


class PairDataset:
    """Pre-tokenized real phone-typing sentence pairs from `t37k_train_pairs.json`."""

    def __init__(self, pieces: Pieces, real_words: set[str], *, typo_boost: float = 1.0):
        raw = json.loads((WORK / "data/t37k_train_pairs.json").read_text(encoding="utf-8"))
        self.items: list[dict[str, Any]] = []
        weights: list[float] = []
        enc_cache: dict[str, list[int]] = {}

        def enc(w: str) -> list[int]:
            got = enc_cache.get(w)
            if got is None:
                got = pieces.core.encode(w).ids
                enc_cache[w] = got
            return got

        for row in raw:
            gold_words = row["gold"]
            typed_words = row["typed"]
            if len(gold_words) != len(typed_words) or not gold_words:
                continue
            gold_ids: list[int] = []
            spans: list[tuple[int, int, str, str, list[int], bool]] = []
            ok = True
            for gw, tw in zip(gold_words, typed_words, strict=True):
                g_enc = enc(gw)
                if not g_enc:
                    ok = False
                    break
                start = len(gold_ids)
                gold_ids.extend(g_enc)
                end = len(gold_ids)
                t_enc = enc(tw) if tw != gw else g_enc
                is_real_typo = (tw != gw) and (tw in real_words)
                spans.append((start, end, gw, tw, t_enc, is_real_typo))
            if not ok or not gold_ids:
                continue
            has_typo = any(gw != tw for _, _, gw, tw, _, _ in spans)
            self.items.append({"ids": gold_ids, "spans": spans, "has_typo": has_typo})
            # Soft log-count weighting, optional boost for sentences containing typos.
            w = (1.0 + math.log(max(1, int(row.get("weight", 1))))) * (
                typo_boost if has_typo else 1.0
            )
            weights.append(w)
        probs = np.array(weights, dtype=np.float64)
        self.probs = probs / probs.sum()
        self.cdf = np.cumsum(self.probs)

    def sample_batch(
        self,
        batch_size: int,
        context: int,
        rng: random.Random,
    ) -> dict[str, torch.Tensor]:
        inputs, labels, letters = _empty_batch(batch_size, context)
        # Contrastive margin triplets: (row, pos, gold_tok, typo_tok, weight)
        m_rows: list[int] = []
        m_pos: list[int] = []
        m_gold: list[int] = []
        m_neg: list[int] = []
        m_wt: list[float] = []
        # Clean identity hard-negative positions: (row, pos, gold_tok)
        c_rows: list[int] = []
        c_pos: list[int] = []
        c_gold: list[int] = []

        draws = np.searchsorted(self.cdf, np.random.random(batch_size))
        draws = np.minimum(draws, len(self.items) - 1)
        for r, idx in enumerate(draws):
            item = self.items[int(idx)]
            ids = item["ids"]
            spans = item["spans"]
            valid_starts = [s for s, _, _, _, _, _ in spans if s <= len(ids) - context - 1]
            start, lead = _fill_window(inputs, labels, r, ids, valid_starts, context, 0.7, rng)
            for s, e, gw, tw, t_enc, is_real_typo in spans:
                first = s - start + len(lead) - 1
                last = e - start + len(lead) - 1
                if first < 0 or first >= context:
                    continue
                end_pos = min(last, context)
                if tw != gw:
                    # Real human typo: always show the actual typed typo letters!
                    if pb_mod.letters(tw):
                        letters[r, first:end_pos] = code(tw)
                        # Record contrastive margin at the first diverging piece!
                        g_tok = ids[s]
                        t_tok = t_enc[0] if t_enc else 0
                        if g_tok > START and t_tok > START and g_tok != t_tok:
                            m_rows.append(r)
                            m_pos.append(first)
                            m_gold.append(g_tok)
                            m_neg.append(t_tok)
                            m_wt.append(1.6 if is_real_typo else 1.0)
                else:
                    # Clean word in real phone typing sentence:
                    # 70% clean identity (prevents FP shift), 15% plain LM, 15% clean prefix
                    u = rng.random()
                    if u < 0.70 and pb_mod.letters(gw):
                        letters[r, first:end_pos] = code(gw)
                        g_tok = ids[s]
                        if g_tok > START:
                            c_rows.append(r)
                            c_pos.append(first)
                            c_gold.append(g_tok)
                    elif u < 0.85 and len(gw) >= 3 and pb_mod.letters(gw):
                        k = rng.randint(1, min(len(gw) - 1, 5))
                        letters[r, first:end_pos] = code(gw[:k])
        return {
            "input_ids": torch.from_numpy(inputs),
            "labels": torch.from_numpy(labels),
            "letters": torch.from_numpy(letters),
            "m_rows": torch.tensor(m_rows, dtype=torch.long),
            "m_pos": torch.tensor(m_pos, dtype=torch.long),
            "m_gold": torch.tensor(m_gold, dtype=torch.long),
            "m_neg": torch.tensor(m_neg, dtype=torch.long),
            "m_wt": torch.tensor(m_wt, dtype=torch.float32),
            "c_rows": torch.tensor(c_rows, dtype=torch.long),
            "c_pos": torch.tensor(c_pos, dtype=torch.long),
            "c_gold": torch.tensor(c_gold, dtype=torch.long),
        }


def _make_hint(
    word: str,
    rng: random.Random,
    *,
    p_none: float,
    p_prefix: float,
    p_slip: float,
    p_twice: float,
) -> str:
    """Four-mode hint generator matching real keyboard inference tasks."""
    u = rng.random()
    if u < p_none:
        return ""
    if u < p_none + p_prefix:
        if len(word) <= 1:
            return word
        if len(word) >= 3 and rng.random() < 0.70:
            cut = rng.randint(2, min(len(word) - 1, 5))
        else:
            cut = rng.randint(1, len(word) - 1)
        return word[:cut]
    if u < p_none + p_prefix + p_slip:
        # Realistic 1-edit or 2-edit typo (on whole word 75% of the time, prefix 25%)
        whole = rng.random() < 0.75 or len(word) <= 2
        base = word if whole else word[: rng.randint(2, len(word))]
        if whole and "'" in word and rng.random() < 0.50:
            # Dropping the apostrophe is the single most common phone typing slip on contractions.
            return word.replace("'", "")
        if whole and word in Noise.seen and rng.random() < 0.45:
            return rng.choice(Noise.seen[word])
        out = real_typo(base) if Noise.kinds else typo(base, rng)
        if out and len(base) >= 4 and rng.random() < p_twice:
            out = real_typo(out) if Noise.kinds else typo(out)
        return out or base
    # Clean full-word identity verification
    return word


class WeightedDomains:
    """Domain-balanced message sampler supporting explicit probabilities like `soda:0.25 bst:0.20`."""

    def __init__(self, spec: str):
        parts = spec.split()
        self.domains: list[tuple[np.ndarray, np.ndarray, np.ndarray]] = []
        weights: list[float] = []
        counts: dict[str, float] = {}
        for part in parts:
            if ":" in part:
                name, w_str = part.rsplit(":", 1)
                counts[name] = counts.get(name, 0.0) + float(w_str)
            else:
                counts[part] = counts.get(part, 0.0) + 1.0
        for name, weight in counts.items():
            ids = (
                load_from_disk(str(WORK / "data" / f"p-{name}")).data.column("ids").combine_chunks()
            )
            tokens = ids.values.to_numpy().astype(np.int32)
            ends = ids.offsets.to_numpy()[1:].astype(np.int64)
            starts = np.concatenate([[0], ends[:-1]])
            self.domains.append((tokens, starts, ends))
            weights.append(weight)
        w_arr = np.array(weights, dtype=np.float64)
        self.probs = w_arr / w_arr.sum()
        self.cdf = np.cumsum(self.probs)

    def sample_ids(self, batch_size: int) -> list[list[int]]:
        dom_draws = np.searchsorted(self.cdf, np.random.random(batch_size))
        dom_draws = np.minimum(dom_draws, len(self.domains) - 1)
        out: list[list[int]] = []
        for d in dom_draws:
            tokens, starts, ends = self.domains[int(d)]
            row = int(np.random.randint(0, len(ends)))
            out.append(tokens[starts[row] : ends[row]].tolist())
        return out


def sample_lm_batch(
    domains: WeightedDomains,
    pieces: Pieces,
    batch_size: int,
    context: int,
    rng: random.Random,
    *,
    p_none: float,
    p_prefix: float,
    p_slip: float,
    p_twice: float,
) -> dict[str, torch.Tensor]:
    inputs, labels, letters = _empty_batch(batch_size, context)
    for r, ids in enumerate(domains.sample_ids(batch_size)):
        words = pieces.words(ids)
        starts = [s for s, _, _ in words if s <= len(ids) - context - 1]
        start, lead = _fill_window(inputs, labels, r, ids, starts, context, 0.5, rng)
        for s, e, word in words:
            first = s - start + len(lead) - 1
            last = e - start + len(lead) - 1
            if word and 0 <= first < context:
                shown = _make_hint(
                    word,
                    rng,
                    p_none=p_none,
                    p_prefix=p_prefix,
                    p_slip=p_slip,
                    p_twice=p_twice,
                )
                if shown:
                    letters[r, first : min(last, context)] = code(shown)
    return {
        "input_ids": torch.from_numpy(inputs),
        "labels": torch.from_numpy(labels),
        "letters": torch.from_numpy(letters),
    }


def _quick_eval(
    model: PieceModel,
    pieces: Pieces,
    val_lines: list[str],
    bst_lines: list[str],
    ranks: dict[str, int],
    channel: pb_mod.Channel,
    cfg: pb_mod.RuleConfig,
) -> dict[str, float]:
    """Fast dev evaluation (~4s on MPS): SODA val + BST val + Auri 90-case."""
    model.eval()
    eng = object.__new__(pb_mod.Engine)
    eng.pieces = pieces
    eng.coreml = None
    eng.model = model
    eng.length = model.config.context
    eng._word_ids = {}
    eng._codes = {}
    eng._row_cache = {}
    eng._trie_words = None
    iv = pe_mod.eval_intrinsic(eng, val_lines, max_lines=500)
    ib = pe_mod.eval_intrinsic(eng, bst_lines, max_lines=400)
    au = pe_mod.eval_auri(eng, channel, cfg)
    return {
        "val_ce": iv["ce"],
        "val_top1": iv["top1"],
        "val_top3": iv["top3"],
        "two1": iv["two_top1"],
        "slip1": iv["slip_top1"],
        "bst_ce": ib["ce"],
        "bst_top1": ib["top1"],
        "auri": float(au["score_75"]),
        "auri_corr": float(au["correction"]),
        "auri_comp": float(au["completion"]),
        "auri_next": float(au["next_word"]),
    }


def cmd_train(args: argparse.Namespace) -> None:
    t0 = time.time()
    random.seed(args.seed)
    np.random.seed(args.seed)
    torch.manual_seed(args.seed)

    device = _pick_device()
    print(f"Device: {device}  init={args.init}  out={args.out}  steps={args.steps}", flush=True)

    pieces = Pieces()
    Noise.load(WORK / "noise.json")
    ranks, _ = pb_mod.load_shipped_lexicon()
    channel = pe_mod.configure_shipped_channel(ranks)
    cfg = pb_mod.RuleConfig()

    init_dir = WORK / "runs" / args.init
    model = PieceModel.from_pretrained(init_dir).to(device)
    teacher: PieceModel | None = None
    if args.kl_weight > 0:
        teacher_dir = WORK / "runs" / (args.teacher or args.init)
        teacher = PieceModel.from_pretrained(teacher_dir).to(device).eval()
        for p in teacher.parameters():
            p.requires_grad_(False)

    ema_model = copy.deepcopy(model).eval()
    for p in ema_model.parameters():
        p.requires_grad_(False)

    domains = WeightedDomains(args.mix)
    pair_ds = (
        PairDataset(pieces, set(ranks), typo_boost=args.pair_typo_boost)
        if args.pair_share > 0
        else None
    )
    val_lines = (WORK / "scratch/validation.txt").read_text(encoding="utf-8").splitlines()
    bst_lines = (WORK / "scratch/bst_val.txt").read_text(encoding="utf-8").splitlines()

    letter_prefixes = ("letter.", "typed.", "char_conv.", "letter_late.", "pre_head.")
    letter_params = [
        p
        for n, p in model.named_parameters()
        if n.startswith(letter_prefixes)
        or (
            args.new_blocks_from >= 0
            and n.startswith("blocks.")
            and int(n.split(".")[1]) >= args.new_blocks_from
        )
    ]
    letter_set = {id(p) for p in letter_params}
    other_params = [p for p in model.parameters() if id(p) not in letter_set]
    opt = torch.optim.AdamW(
        [
            {"params": other_params, "lr": args.lr, "lr_mult": 1.0},
            {
                "params": letter_params,
                "lr": args.lr * args.letter_lr_mult,
                "lr_mult": args.letter_lr_mult,
            },
        ],
        betas=(0.9, 0.98),
        weight_decay=args.weight_decay,
    )
    warmup = max(1, min(args.warmup, args.steps // 5))

    def lr_at(step: int) -> float:
        if step < warmup:
            return args.lr * (step + 1) / warmup
        prog = (step - warmup) / max(1, args.steps - warmup)
        return args.lr * (0.1 + 0.9 * 0.5 * (1.0 + math.cos(math.pi * prog)))

    out_dir = WORK / "runs" / args.out
    out_dir.mkdir(parents=True, exist_ok=True)
    rng = random.Random(args.seed)

    base_metrics = _quick_eval(model, pieces, val_lines, bst_lines, ranks, channel, cfg)
    print(
        f"[step     0] val_ce={base_metrics['val_ce']:.4f} top1={100 * base_metrics['val_top1']:.2f} "
        f"two1={100 * base_metrics['two1']:.2f} slip1={100 * base_metrics['slip1']:.2f} "
        f"bst_ce={base_metrics['bst_ce']:.4f} auri={base_metrics['auri']:.2f} "
        f"({int(base_metrics['auri_corr'])}/{int(base_metrics['auri_comp'])}/{int(base_metrics['auri_next'])})",
        flush=True,
    )

    best_score = -1e9
    pair_bs = int(round(args.batch * args.pair_share)) if pair_ds is not None else 0
    lm_bs = args.batch - pair_bs
    running_ce = 0.0
    running_kl = 0.0
    running_mg = 0.0
    log_n = 0

    for step in range(1, args.steps + 1):
        model.train()
        cur_lr = lr_at(step - 1)
        for pg in opt.param_groups:
            pg["lr"] = cur_lr * float(pg.get("lr_mult", 1.0))

        opt.zero_grad(set_to_none=True)
        total_loss = torch.tensor(0.0, device=device)

        if lm_bs > 0:
            lm_b = sample_lm_batch(
                domains,
                pieces,
                lm_bs,
                model.config.context,
                rng,
                p_none=args.p_none,
                p_prefix=args.p_prefix,
                p_slip=args.p_slip,
                p_twice=args.p_twice,
            )
            ids_t = lm_b["input_ids"].to(device)
            let_t = lm_b["letters"].to(device)
            lbl_t = lm_b["labels"].to(device)
            logits = _forward_with_optional_qat(model, ids_t, let_t, args.qat_bits)
            ce = nn.functional.cross_entropy(
                logits.flatten(0, 1), lbl_t.flatten(), label_smoothing=args.label_smoothing
            )
            loss_lm = ce * (lm_bs / args.batch)
            running_ce += float(ce.detach().cpu())
            if teacher is not None and args.kl_weight > 0:
                with torch.no_grad():
                    t_logits = teacher(ids_t, letters=let_t).logits
                mask = (lbl_t != IGNORE).float()
                has_hint = (let_t[..., 0] > 0).float()
                pos_kl_w = mask * torch.where(
                    has_hint > 0,
                    torch.tensor(1.0, device=device),
                    torch.tensor(args.kl_plain_mult, device=device),
                )
                t_logp = torch.log_softmax(t_logits.float(), dim=-1)
                s_logp = torch.log_softmax(logits.float(), dim=-1)
                kl_per_pos = (t_logp.exp() * (t_logp - s_logp)).sum(dim=-1)
                kl = (kl_per_pos * pos_kl_w).sum() / mask.sum().clamp(min=1)
                loss_lm = loss_lm + (args.kl_weight * (lm_bs / args.batch)) * kl
                running_kl += float(kl.detach().cpu())
            total_loss = total_loss + loss_lm

        if pair_bs > 0 and pair_ds is not None:
            pb_b = pair_ds.sample_batch(pair_bs, model.config.context, rng)
            ids_p = pb_b["input_ids"].to(device)
            let_p = pb_b["letters"].to(device)
            lbl_p = pb_b["labels"].to(device)
            logits_p = _forward_with_optional_qat(model, ids_p, let_p, args.qat_bits)
            ce_p = nn.functional.cross_entropy(logits_p.flatten(0, 1), lbl_p.flatten())
            loss_p = ce_p * (pair_bs / args.batch)
            if args.margin_weight > 0 and len(pb_b["m_rows"]) > 0:
                mr = pb_b["m_rows"].to(device)
                mp = pb_b["m_pos"].to(device)
                mg = pb_b["m_gold"].to(device)
                mn = pb_b["m_neg"].to(device)
                mw = pb_b["m_wt"].to(device)
                sel = logits_p[mr, mp]
                logp_sel = torch.log_softmax(sel.float(), dim=-1)
                idx = torch.arange(len(mr), device=device)
                diff = logp_sel[idx, mg] - logp_sel[idx, mn]
                mg_loss = (nn.functional.softplus(args.margin_target - diff) * mw).mean()
                loss_p = loss_p + args.margin_weight * mg_loss
                running_mg += float(mg_loss.detach().cpu())
            if args.margin_weight > 0 and args.clean_margin_mult > 0 and len(pb_b["c_rows"]) > 0:
                cr = pb_b["c_rows"].to(device)
                cp = pb_b["c_pos"].to(device)
                cg = pb_b["c_gold"].to(device)
                sel_c = logits_p[cr, cp]
                logp_c = torch.log_softmax(sel_c.float(), dim=-1)
                idx_c = torch.arange(len(cr), device=device)
                gold_lp = logp_c[idx_c, cg]
                # Online hard-negative mining: highest-scoring wrong token at each clean position
                masked_c = logp_c.clone()
                masked_c[idx_c, cg] = -1e9
                hard_neg_lp = masked_c.max(dim=-1).values
                clean_mg = nn.functional.softplus(
                    args.margin_target - (gold_lp - hard_neg_lp)
                ).mean()
                loss_p = loss_p + (args.margin_weight * args.clean_margin_mult) * clean_mg
            if teacher is not None and args.kl_weight > 0:
                with torch.no_grad():
                    t_logits_p = teacher(ids_p, letters=let_p).logits
                mask_p = (lbl_p != IGNORE).unsqueeze(-1)
                t_logp_p = torch.log_softmax(t_logits_p.float(), dim=-1)
                s_logp_p = torch.log_softmax(logits_p.float(), dim=-1)
                kl_p = (
                    (t_logp_p.exp() * (t_logp_p - s_logp_p)).sum(dim=-1) * mask_p.squeeze(-1)
                ).sum() / mask_p.sum().clamp(min=1)
                loss_p = loss_p + (args.kl_weight * 0.5 * (pair_bs / args.batch)) * kl_p
            total_loss = total_loss + loss_p

        total_loss.backward()
        torch.nn.utils.clip_grad_norm_(model.parameters(), 1.0)
        opt.step()

        # EMA update
        decay = min(args.ema_decay, (1.0 + step) / (10.0 + step))
        with torch.no_grad():
            for ep, mp in zip(ema_model.parameters(), model.parameters(), strict=True):
                ep.mul_(decay).add_(mp.data, alpha=1.0 - decay)

        log_n += 1
        if step % args.eval_steps == 0 or step == args.steps:
            em = _quick_eval(ema_model, pieces, val_lines, bst_lines, ranks, channel, cfg)
            # Composite selection score: lower val_ce & bst_ce, higher two1 & slip1 & auri
            sel_score = (
                -1.5 * em["val_ce"]
                - 1.0 * em["bst_ce"]
                + 3.0 * em["two1"]
                + 4.0 * em["slip1"]
                + 0.04 * em["auri"]
            )
            marker = ""
            if sel_score > best_score:
                best_score = sel_score
                ema_model.save_pretrained(out_dir / "best")
                marker = " *BEST*"
            print(
                f"[step {step:5d}] lr={cur_lr:.2e} ce={running_ce / log_n:.3f} kl={running_kl / log_n:.3f} "
                f"mg={running_mg / log_n:.3f} | val_ce={em['val_ce']:.4f} top1={100 * em['val_top1']:.2f} "
                f"two1={100 * em['two1']:.2f} slip1={100 * em['slip1']:.2f} bst_ce={em['bst_ce']:.4f} "
                f"auri={em['auri']:.2f} ({int(em['auri_corr'])}/{int(em['auri_comp'])}/{int(em['auri_next'])}) "
                f"[{time.time() - t0:.0f}s]{marker}",
                flush=True,
            )
            running_ce = running_kl = running_mg = 0.0
            log_n = 0

    model.eval().save_pretrained(out_dir / "last")
    ema_model.eval().save_pretrained(out_dir / "ema")
    print(f"Saved {out_dir}/{{best,ema,last}} in {time.time() - t0:.1f}s", flush=True)


def cmd_soup(args: argparse.Namespace) -> None:
    """Weighted average of multiple PieceModel checkpoints (+ optional temperature scaling)."""
    specs: list[tuple[str, float]] = []
    for raw in args.models:
        name, w_str = raw.rsplit(":", 1)
        specs.append((name, float(w_str)))
    total_w = sum(w for _, w in specs)
    specs = [(name, w / total_w) for name, w in specs]
    base_model = PieceModel.from_pretrained(WORK / "runs" / specs[0][0]).eval()
    acc = {k: v.float() * specs[0][1] for k, v in base_model.state_dict().items()}
    for name, w in specs[1:]:
        m = PieceModel.from_pretrained(WORK / "runs" / name).eval()
        for k, v in m.state_dict().items():
            acc[k] = acc[k] + v.float() * w
    if args.temp != 1.0:
        # Scale `out.weight` by 1/temp -> exact equivalent of logits / temp at inference!
        acc["out.weight"] = acc["out.weight"] / args.temp
    base_model.load_state_dict({k: v.to(dtype=torch.float32) for k, v in acc.items()})
    out_dir = WORK / "runs" / args.out
    out_dir.mkdir(parents=True, exist_ok=True)
    base_model.save_pretrained(out_dir)
    print(f"Wrote soup {out_dir} from {specs} (temp={args.temp})")


def cmd_upgrade(args: argparse.Namespace) -> None:
    """Function-preserving architecture upgrade from an existing PieceModel checkpoint."""
    base = PieceModel.from_pretrained(WORK / "runs" / args.init).eval()
    old_cfg = base.config
    new_layers = old_cfg.num_hidden_layers + args.add_layers
    new_cfg = PieceConfig(
        vocab_size=old_cfg.vocab_size,
        embedding_size=old_cfg.embedding_size,
        hidden_size=old_cfg.hidden_size,
        intermediate_size=old_cfg.intermediate_size,
        num_hidden_layers=new_layers,
        context=old_cfg.context,
        dropout=old_cfg.dropout,
        kv_heads=old_cfg.kv_heads,
        act=old_cfg.act,
        norm=old_cfg.norm,
        qk_norm=old_cfg.qk_norm,
        gate=old_cfg.gate,
        letter_size=old_cfg.letter_size,
        char_conv=args.char_conv or getattr(old_cfg, "char_conv", False),
        letter_fusion=args.letter_fusion or getattr(old_cfg, "letter_fusion", False),
        pre_head_dim=args.pre_head_dim or getattr(old_cfg, "pre_head_dim", 0),
    )
    upgraded = PieceModel(new_cfg).eval()
    base_sd = base.state_dict()
    up_sd = upgraded.state_dict()
    # Copy all matching existing parameters verbatim.
    for k, v in base_sd.items():
        if k in up_sd and up_sd[k].shape == v.shape:
            up_sd[k] = v.clone()
    # Zero-initialize newly added residual output projections so Step 0 is an exact identity!
    for layer_idx in range(old_cfg.num_hidden_layers, new_layers):
        up_sd[f"blocks.{layer_idx}.mix.weight"].zero_()
        up_sd[f"blocks.{layer_idx}.down.weight"].zero_()
    if args.char_conv and not getattr(old_cfg, "char_conv", False):
        up_sd["char_conv.proj2.weight"].zero_()
        up_sd["char_conv.proj2.bias"].zero_()
    if args.letter_fusion and not getattr(old_cfg, "letter_fusion", False):
        up_sd["letter_late.3.weight"].zero_()
        up_sd["letter_late.3.bias"].zero_()
    if args.pre_head_dim > 0 and getattr(old_cfg, "pre_head_dim", 0) == 0:
        up_sd["pre_head.down.weight"].zero_()
    upgraded.load_state_dict(up_sd)

    # Verify exact function preservation on a random input batch!
    torch.manual_seed(0)
    ids = torch.randint(1, 200, (2, old_cfg.context))
    let = torch.randint(0, 27, (2, old_cfg.context, LETTERS))
    with torch.no_grad():
        diff = (
            (upgraded(ids, letters=let).logits - base(ids, letters=let).logits).abs().max().item()
        )
    n_params = sum(p.numel() for p in upgraded.parameters())
    out_dir = WORK / "runs" / args.out
    out_dir.mkdir(parents=True, exist_ok=True)
    upgraded.save_pretrained(out_dir)
    print(
        f"Upgraded {args.init} -> {args.out}: params={n_params:,} "
        f"(layers={new_layers}, char_conv={new_cfg.char_conv}, "
        f"letter_fusion={new_cfg.letter_fusion}, pre_head={new_cfg.pre_head_dim}) "
        f"step0_max_diff={diff:.2e}"
    )


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="cmd", required=True)

    pt = sub.add_parser("train")
    pt.add_argument("out", help="Output run folder under $WORK/runs/")
    pt.add_argument("--init", default="soup_i7_e")
    pt.add_argument("--teacher", default=None)
    pt.add_argument("--mix", default="soda:0.25 web-edu:0.25 msc:0.20 bst:0.15 persona:0.15")
    pt.add_argument("--steps", type=int, default=2000)
    pt.add_argument("--batch", type=int, default=256)
    pt.add_argument("--lr", type=float, default=1.5e-4)
    pt.add_argument("--warmup", type=int, default=150)
    pt.add_argument("--weight-decay", type=float, default=0.015)
    pt.add_argument("--eval-steps", type=int, default=400)
    pt.add_argument("--ema-decay", type=float, default=0.995)
    pt.add_argument("--kl-weight", type=float, default=0.08)
    pt.add_argument("--kl-plain-mult", type=float, default=1.0)
    pt.add_argument("--letter-lr-mult", type=float, default=1.0)
    pt.add_argument("--new-blocks-from", type=int, default=-1)
    pt.add_argument("--pair-share", type=float, default=0.10)
    pt.add_argument("--pair-typo-boost", type=float, default=1.0)
    pt.add_argument("--margin-weight", type=float, default=0.05)
    pt.add_argument("--clean-margin-mult", type=float, default=0.0)
    pt.add_argument("--margin-target", type=float, default=3.5)
    pt.add_argument("--label-smoothing", type=float, default=0.0)
    pt.add_argument("--p-none", type=float, default=0.35)
    pt.add_argument("--p-prefix", type=float, default=0.25)
    pt.add_argument("--p-slip", type=float, default=0.25)
    pt.add_argument("--p-twice", type=float, default=0.22)
    pt.add_argument("--qat-bits", type=int, default=0)
    pt.add_argument("--seed", type=int, default=20261230)

    ps = sub.add_parser("soup")
    ps.add_argument("out", help="Output run folder under $WORK/runs/")
    ps.add_argument("models", nargs="+", help="Pairs of RUN:WEIGHT")
    ps.add_argument("--temp", type=float, default=1.0)

    pu = sub.add_parser("upgrade")
    pu.add_argument("out", help="Output run folder under $WORK/runs/")
    pu.add_argument("--init", required=True)
    pu.add_argument("--add-layers", type=int, default=0)
    pu.add_argument("--char-conv", action="store_true")
    pu.add_argument("--letter-fusion", action="store_true")
    pu.add_argument("--pre-head-dim", type=int, default=0)

    args = parser.parse_args()
    if args.cmd == "train":
        cmd_train(args)
    elif args.cmd == "soup":
        cmd_soup(args)
    else:
        cmd_upgrade(args)


if __name__ == "__main__":
    main()
