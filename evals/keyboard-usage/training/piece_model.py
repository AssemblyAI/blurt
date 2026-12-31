"""The next-word model over word pieces, with the letters typed so far
in the current word as a second input."""

from __future__ import annotations

import random

import numpy as np
import torch
from tokenizers import Tokenizer
from torch import nn

from nextword_model import SHIPPED, WORK, NextWordConfig, NextWordModel

END = "</w>"
START = 1
LETTERS = 16
KNOWN = set(SHIPPED.joinpath("words.txt").read_text().splitlines()[1:])
ROWS = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
NEAR = {
    key: "".join(
        other
        for r, row in enumerate(ROWS)
        for c, other in enumerate(row)
        if other != key and abs(r - y) <= 1 and abs(c - x) <= 1
    )
    for y, line in enumerate(ROWS)
    for x, key in enumerate(line)
}


class PieceConfig(NextWordConfig):
    model_type = "blurt-next-piece"

    def __init__(
        self,
        vocab_size=8192,
        context=16,
        letter_size=32,
        char_conv=False,
        letter_fusion=False,
        pre_head_dim=0,
        **kwargs,
    ):
        super().__init__(vocab_size=vocab_size, context=context, **kwargs)
        self.letter_size = letter_size
        self.char_conv = char_conv
        self.letter_fusion = letter_fusion
        self.pre_head_dim = pre_head_dim


class CharConvEncoder(nn.Module):
    """Shift-invariant multi-scale character n-gram (3-gram + 5-gram) pooled encoder.

    Complements the positional slot MLP so insertions, deletions, and transpositions
    (which shift all subsequent letter indices) still produce matching n-gram features.
    """

    def __init__(self, letter_size: int, hidden_size: int, conv_channels: int = 64):
        super().__init__()
        self.conv3 = nn.Conv1d(letter_size, conv_channels, kernel_size=3, padding=1)
        self.conv5 = nn.Conv1d(letter_size, conv_channels, kernel_size=5, padding=2)
        pooled = conv_channels * 4  # (conv3 + conv5) x (max + mean)
        self.norm = nn.LayerNorm(pooled)
        self.proj1 = nn.Linear(pooled, hidden_size)
        self.proj2 = nn.Linear(hidden_size, hidden_size)

    def forward(self, emb: torch.Tensor, letters: torch.Tensor) -> torch.Tensor:
        # emb: (B, N, L, C), letters: (B, N, L)
        b, n, seq_l, c = emb.shape
        x = emb.reshape(b * n, seq_l, c).transpose(1, 2)  # (BN, C, L)
        mask = (letters > 0).reshape(b * n, 1, seq_l).to(x.dtype)
        h = torch.cat([torch.relu(self.conv3(x)), torch.relu(self.conv5(x))], dim=1) * mask
        # Masked max + mean over the 16-letter axis (Core ML friendly ops).
        h_max = h.amax(dim=-1)
        h_mean = h.sum(dim=-1) / mask.sum(dim=-1).clamp(min=1.0)
        feat = self.norm(torch.cat([h_max, h_mean], dim=-1))
        out = self.proj2(torch.relu(self.proj1(feat)))
        return out.reshape(b, n, -1)


class PreHeadFFN(nn.Module):
    """Residual ReLU-squared FFN applied after transformer blocks before vocab projection."""

    def __init__(self, hidden_size: int, width: int):
        super().__init__()
        self.norm = nn.LayerNorm(hidden_size)
        self.up = nn.Linear(hidden_size, width, bias=False)
        self.down = nn.Linear(width, hidden_size, bias=False)

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        h = torch.relu(self.up(self.norm(x)))
        return x + self.down(h * h)


class PieceModel(NextWordModel):
    config_class = PieceConfig  # type: ignore[assignment]  # the letters are one more setting

    def __init__(self, config: PieceConfig):
        super().__init__(config)
        self.letter = nn.Embedding(28, config.letter_size)
        self.typed = nn.Sequential(
            nn.Linear(LETTERS * config.letter_size, config.hidden_size),
            nn.ReLU(),
            nn.Linear(config.hidden_size, config.hidden_size),
        )
        self.char_conv = (
            CharConvEncoder(config.letter_size, config.hidden_size) if config.char_conv else None
        )
        self.letter_late = (
            nn.Sequential(
                nn.LayerNorm(config.hidden_size),
                nn.Linear(config.hidden_size, config.hidden_size),
                nn.ReLU(),
                nn.Linear(config.hidden_size, config.hidden_size),
            )
            if config.letter_fusion
            else None
        )
        self.pre_head = (
            PreHeadFFN(config.hidden_size, config.pre_head_dim) if config.pre_head_dim > 0 else None
        )
        self.post_init()

    def _encode_letters(self, letters: torch.Tensor) -> tuple[torch.Tensor, torch.Tensor]:
        emb = self.letter(letters)
        active = (letters[..., :1] > 0).to(emb.dtype)
        vec = self.typed(emb.flatten(-2))
        if self.char_conv is not None:
            vec = vec + self.char_conv(emb, letters)
        return vec * active, active

    def _post_blocks(
        self, x: torch.Tensor, letter_vec: torch.Tensor | None, active: torch.Tensor | None
    ) -> torch.Tensor:
        if self.letter_late is not None and letter_vec is not None and active is not None:
            x = x + self.letter_late(letter_vec) * active
        if self.pre_head is not None:
            x = self.pre_head(x)
        return x

    def _run_backbone(self, emb: torch.Tensor, letters: torch.Tensor | None = None) -> torch.Tensor:
        x = self.enter(emb)
        letter_vec: torch.Tensor | None = None
        active: torch.Tensor | None = None
        if letters is not None:
            letter_vec, active = self._encode_letters(letters)
            x = x + letter_vec
        for block in self.blocks:
            x = block(x)
        return self.out(self.norm(self._post_blocks(x, letter_vec, active)))

    def hidden(self, input_ids: torch.Tensor, letters: torch.Tensor | None = None) -> torch.Tensor:
        """Run transformer blocks + norm + out projection before the vocabulary matmul."""
        return self._run_backbone(self.embedding(input_ids) * 4.0, letters)

    def forward(self, input_ids, letters=None, labels=None, **_):  # type: ignore[override]  # called by keyword
        logits = (
            self._run_backbone(self.drop(self.embedding(input_ids) * 4.0), letters)
            @ self.embedding.weight.T
        )
        loss = None
        if labels is not None:
            loss = nn.functional.cross_entropy(logits.flatten(0, 1), labels.flatten())
        from transformers.modeling_outputs import CausalLMOutput

        return CausalLMOutput(loss=loss, logits=logits)


class Pieces:
    def __init__(self):
        self.core = Tokenizer.from_file(str(WORK / "pieces/tokenizer.json"))
        vocab = self.core.get_vocab()
        names = sorted(vocab, key=vocab.get)
        self.final = [name.endswith(END) for name in names]
        self.text = [name.removesuffix(END) for name in names]

    def words(self, ids: list[int]) -> list[tuple[int, int, str]]:
        """Each whole word in a run of pieces: where it starts, where it ends, its spelling."""
        found, start = [], 0
        for i, piece in enumerate(ids):
            if piece == 0:
                found.append((start, i + 1, ""))
                start = i + 1
            elif self.final[piece]:
                found.append((start, i + 1, "".join(self.text[p] for p in ids[start : i + 1])))
                start = i + 1
        return found


def code(typed: str) -> list[int]:
    out = [27 if c == "'" else ord(c) - 96 for c in typed[:LETTERS]]
    return out + [0] * (LETTERS - len(out))


def typo(word: str, rng=random) -> str:
    """One slip of the kind a thumb makes: a neighbouring key, two letters swapped,
    one missed, or one doubled."""
    at = rng.randrange(len(word))
    kind = rng.random()
    if kind < 0.45 or len(word) < 2:
        near = NEAR.get(word[at], "")
        return word[:at] + (rng.choice(near) if near else word[at]) + word[at + 1 :]
    if kind < 0.65:
        at = min(at, len(word) - 2)
        return word[:at] + word[at + 1] + word[at] + word[at + 2 :]
    if kind < 0.85:
        return word[:at] + word[at + 1 :]
    return word[:at] + word[at] + word[at:]


class Noise:
    """How the letters shown in training go wrong. `slip` is the share of typed words
    with an error and `whole` the share typed to the end. `real`, when loaded, holds
    what people typing on phones did: for a word, misspellings seen of it; and how
    often each kind of slip happens, with which letter for which."""

    slip = 0.3
    whole = 0.4
    seen: dict[str, list[str]] = {}
    kinds: list[float] = []
    swaps: dict[str, tuple[list[str], list[float]]] = {}
    extra: tuple[list[str], list[float]] = ([], [])
    twice = 0.0

    @classmethod
    def load(cls, path) -> None:
        import json

        found = json.loads(path.read_text())
        cls.seen = found["seen"]
        cls.kinds = found["kinds"]
        cls.swaps = {k: (list(v), list(v.values())) for k, v in found["swaps"].items()}
        cls.extra = (list(found["extra"]), list(found["extra"].values()))
        cls.twice = found["twice"]


def real_typo(word: str) -> str:
    """One slip drawn from how often each kind was seen in real phone typing."""
    kind = random.choices(range(4), Noise.kinds)[0]
    at = random.randrange(len(word))
    if kind == 0 and word[at] in Noise.swaps:
        letters, weights = Noise.swaps[word[at]]
        return word[:at] + random.choices(letters, weights)[0] + word[at + 1 :]
    if kind == 1 and len(word) > 1:
        at = min(at, len(word) - 2)
        return word[:at] + word[at + 1] + word[at] + word[at + 2 :]
    if kind == 2 and len(word) > 1:
        return word[:at] + word[at + 1 :]
    if kind == 3 and Noise.extra[0]:
        return word[:at] + random.choices(*Noise.extra)[0] + word[at:]
    return typo(word)


def typed(word: str, share: float) -> str:
    """What might be on screen while this word is being typed: nothing, its first
    letters or all of it, sometimes with a slip."""
    if random.random() >= share:
        return ""
    whole = random.random() < Noise.whole
    cut = len(word) if whole else random.randint(1, len(word))
    if random.random() >= Noise.slip:
        return word[:cut]
    if not Noise.kinds:
        return typo(word[:cut])
    if whole and word in Noise.seen and random.random() < 0.5:
        return random.choice(Noise.seen[word])
    out = real_typo(word[:cut])
    return real_typo(out) if out and random.random() < Noise.twice else out


def windows(context: int, pieces: Pieces, share: float):
    def collate(rows):
        inputs, labels, letters = [], [], np.zeros((len(rows), context, LETTERS), dtype=np.int64)
        for r, row in enumerate(rows):
            ids = row["ids"]
            words = pieces.words(ids)
            if random.random() < 0.5 or len(ids) <= context:
                start, lead = 0, [START]
            else:
                # Elsewhere a window opens on a word, so every word in it is whole.
                starts = [s for s, _, _ in words if s <= len(ids) - context - 1]
                start, lead = random.choice(starts), []
            piece = lead + ids[start : start + context + 1 - len(lead)]
            pad = context + 1 - len(piece)
            inputs.append(piece[:-1] + [0] * pad)
            labels.append([t or -100 for t in piece[1:]] + [-100] * pad)
            for s, e, word in words:
                # The position that predicts a piece is the one before it in the window.
                first, last = s - start + len(lead) - 1, e - start + len(lead) - 1
                if word and first >= 0 and first < context and (shown := typed(word, share)):
                    letters[r, first : min(last, context)] = code(shown)
        return {
            "input_ids": torch.tensor(inputs),
            "labels": torch.tensor(labels),
            "letters": torch.from_numpy(letters),
        }

    return collate


def suggest(model, pieces: Pieces, contexts, hints, beams=5, depth=4, keep=3):
    """The likeliest whole words after each context, each with its log-probability, found
    by spelling them out a piece at a time. `hints` holds what is typed of the word so far, or ''.
    Selects terminal and non-terminal pieces separately so single-piece words never starve
    multi-piece words or `keep`."""
    length = model.config.context
    device = model.device
    emb_t = model.embedding.weight.T
    final_mask = torch.tensor(pieces.final, device=device, dtype=torch.bool)
    nonfinal_mask = ~final_mask
    final_mask[:2] = False
    nonfinal_mask[:2] = False
    term_k = max(keep, beams)
    done: list[list[tuple[float, list[int]]]] = [[] for _ in contexts]
    live: list[list[tuple[float, list[int]]]] = [[(0.0, [])] for _ in contexts]
    for _ in range(depth):
        rows = [(i, score, part) for i, beam in enumerate(live) for score, part in beam]
        live = [[] for _ in contexts]
        for at in range(0, len(rows), 2048):
            batch = rows[at : at + 2048]
            ids = np.zeros((len(batch), length), dtype=np.int64)
            letters = np.zeros((len(batch), length, LETTERS), dtype=np.int64)
            last = []
            for r, (i, _, part) in enumerate(batch):
                seen = (contexts[i] + part)[-length:]
                ids[r, : len(seen)] = seen
                last.append(len(seen) - 1)
                if hints[i]:
                    letters[r, max(0, len(seen) - 1 - len(part)) : len(seen)] = code(hints[i])
            with torch.no_grad():
                t_ids = torch.from_numpy(ids).to(device)
                t_let = torch.from_numpy(letters).to(device)
                h_last = model.hidden(t_ids, t_let)[
                    torch.arange(len(batch), device=device), torch.tensor(last, device=device)
                ]
                out = (h_last @ emb_t).float()
                out[:, :2] = -1e9
                lp = torch.log_softmax(out, -1)
                t_top = lp.masked_fill(~final_mask, -1e9).topk(term_k)
                n_top = lp.masked_fill(~nonfinal_mask, -1e9).topk(beams)
                tv, ti = t_top.values.cpu().tolist(), t_top.indices.cpu().tolist()
                nv, ni = n_top.values.cpu().tolist(), n_top.indices.cpu().tolist()
            for (i, score, part), tvs, tis, nvs, nis in zip(batch, tv, ti, nv, ni, strict=True):
                for value, pick in zip(tvs, tis, strict=True):
                    done[i].append((score + value, part + [pick]))
                for value, pick in zip(nvs, nis, strict=True):
                    live[i].append((score + value, part + [pick]))
        for i in range(len(contexts)):
            by_word: dict[str, tuple[float, list[int]]] = {}
            for sc, part in done[i]:
                word = "".join(pieces.text[p] for p in part)
                if word not in by_word or sc > by_word[word][0]:
                    by_word[word] = (sc, part)
            done[i] = sorted(by_word.values(), reverse=True)[:keep]
            floor = done[i][-1][0] if len(done[i]) == keep else -1e9
            live[i] = sorted((b for b in live[i] if b[0] > floor), reverse=True)[:beams]
        if not any(live):
            break
    return [
        [(score, "".join(pieces.text[p] for p in part)) for score, part in found] for found in done
    ]


def score(model, pieces: Pieces, lines: list[str]) -> dict[str, float]:
    """Whole-word scores on held-out lines, at the positions the word model is scored
    on (targets in the keyboard's word list, never a line's first word): the next word
    with nothing typed, with its first two letters typed, and with all of it typed
    with one slip."""
    length = model.config.context
    rng = random.Random(7)
    contexts, gold = [], []
    for line, found in zip(lines, pieces.core.encode_batch(lines), strict=True):
        ids = [START] + found.ids
        for (start, _, word), text in zip(pieces.words(found.ids), line.split(), strict=True):
            assert word == text, (word, text)
            if start and word in KNOWN:
                contexts.append(ids[: start + 1][-length:])
                gold.append(word)
    model.eval()
    result: dict[str, float] = {"n": len(gold)}
    tests: dict[str, list[str | None]] = {
        "": ["" for _ in gold],
        "two_": [word[:2] if len(word) > 2 else None for word in gold],
        "slip_": [typo(word, rng) if len(word) > 3 else None for word in gold],
    }
    for name, hints in tests.items():
        use = [i for i, hint in enumerate(hints) if hint is not None]
        found = suggest(model, pieces, [contexts[i] for i in use], [hints[i] for i in use])
        result[name + "top1"] = sum(
            gold[i] in [w for _, w in words[:1]] for i, words in zip(use, found, strict=True)
        ) / len(use)
        result[name + "top3"] = sum(
            gold[i] in [w for _, w in words] for i, words in zip(use, found, strict=True)
        ) / len(use)
    return result
