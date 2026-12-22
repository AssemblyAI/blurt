# /// script
# requires-python = ">=3.11"
# dependencies = ["numpy", "tokenizers", "torch", "transformers>=5.27"]
# ///
"""The keyboard's next-word model as a `transformers` model, with its tokenizer.

A causal Transformer over a 16,384-word vocabulary. Word vectors are 128 wide and
shared between input and output; the blocks run at `hidden_size`. Attention adds
a learned per-head penalty for each word of distance instead of position vectors.
"""

from __future__ import annotations

import os
from pathlib import Path

import torch
from tokenizers import Regex, Tokenizer, models, normalizers, pre_tokenizers
from torch import nn
from transformers import PretrainedConfig, PreTrainedModel, PreTrainedTokenizerFast
from transformers.modeling_outputs import CausalLMOutput

# Downloads, prepared datasets and checkpoints live outside the repository.
WORK = Path(os.environ.get("BLURT_KEYBOARD_WORK", Path.home() / "blurt-keyboard-training-work"))
REPO = Path(__file__).resolve().parents[3]
SHIPPED = REPO / "App/BlurtiOS/BlurtKeyboard/NextWord"
HEAD = 32


class NextWordConfig(PretrainedConfig):
    model_type = "blurt-next-word"

    def __init__(
        self,
        vocab_size=16384,
        embedding_size=128,
        hidden_size=256,
        intermediate_size=768,
        num_hidden_layers=4,
        context=12,
        dropout=0.06,
        kv_heads=0,
        act="relu",
        norm="layer",
        qk_norm=False,
        gate=False,
        **kwargs,
    ):
        super().__init__(**kwargs)
        self.vocab_size = vocab_size
        self.embedding_size = embedding_size
        self.hidden_size = hidden_size
        self.intermediate_size = intermediate_size
        self.num_hidden_layers = num_hidden_layers
        self.context = context
        self.dropout = dropout
        # Experimental shapes; the defaults are the shipped model.
        self.kv_heads = kv_heads  # key/value heads shared by the query heads; 0 gives each its own
        self.act = act  # relu, or relu2 for its square
        self.norm = norm  # layer or rms
        self.qk_norm = qk_norm
        self.gate = gate  # a per-head switch on what attention adds


class Block(nn.Module):
    def __init__(self, config: NextWordConfig):
        super().__init__()
        width, heads = config.hidden_size, config.hidden_size // HEAD
        norm = nn.RMSNorm if config.norm == "rms" else nn.LayerNorm
        self.shared = config.kv_heads or heads
        self.square, self.qk_norm = config.act == "relu2", config.qk_norm
        self.ln1 = norm(width)
        self.qkv = nn.Linear(width, width + 2 * self.shared * HEAD, bias=False)
        self.mix = nn.Linear(width, width, bias=False)
        self.gate = nn.Linear(width, heads) if config.gate else None
        self.ln2 = norm(width)
        self.up = nn.Linear(width, config.intermediate_size, bias=False)
        self.down = nn.Linear(config.intermediate_size, width, bias=False)
        slopes = torch.tensor(([0.02, 0.2, 1.0, 3.0] * heads)[:heads])
        self.relative = nn.Parameter(-slopes[:, None] * torch.arange(config.context)[None, :])

    def forward(self, x):
        b, n, width = x.shape
        normed = self.ln1(x)
        heads, shared = width // HEAD, self.shared
        if shared == heads:
            # The shipped shape, written the way the Core ML converter can trace.
            q, k, v = self.qkv(normed).view(b, n, 3, -1, HEAD).permute(2, 0, 3, 1, 4)
        else:
            q, k, v = self.qkv(normed).split([width, shared * HEAD, shared * HEAD], dim=-1)
            q = q.view(b, n, heads, HEAD).transpose(1, 2)
            k, v = (
                t.view(b, n, shared, HEAD).transpose(1, 2).repeat_interleave(heads // shared, dim=1)
                for t in (k, v)
            )
        if self.qk_norm:
            q, k = (nn.functional.normalize(t, dim=-1) * HEAD**0.25 * 2 for t in (q, k))
        back = torch.arange(n, device=x.device)[:, None] - torch.arange(n, device=x.device)
        bias = torch.where(back >= 0, self.relative[:, back.clamp(min=0)], -1e6)
        mixed = nn.functional.scaled_dot_product_attention(q, k, v, attn_mask=bias)
        if self.gate is not None:
            mixed = mixed * torch.sigmoid(self.gate(normed)).transpose(1, 2)[..., None]
        x = x + self.mix(mixed.transpose(1, 2).reshape(b, n, width))
        wide = torch.relu(self.up(self.ln2(x)))
        return x + self.down(wide * wide if self.square else wide)


class NextWordModel(PreTrainedModel):
    config_class = NextWordConfig

    def __init__(self, config: NextWordConfig):
        super().__init__(config)
        self.embedding = nn.Embedding(config.vocab_size, config.embedding_size)
        self.enter = nn.Linear(config.embedding_size, config.hidden_size, bias=False)
        self.blocks = nn.ModuleList(Block(config) for _ in range(config.num_hidden_layers))
        self.norm = nn.LayerNorm(config.hidden_size)
        self.out = nn.Linear(config.hidden_size, config.embedding_size, bias=False)
        self.drop = nn.Dropout(config.dropout)
        self.post_init()

    def _init_weights(self, module):
        if isinstance(module, nn.Embedding):
            nn.init.normal_(module.weight, std=module.embedding_dim**-0.5)

    def forward(self, input_ids, labels=None, **_):
        return self.finish(self.enter(self.drop(self.embedding(input_ids) * 4.0)), labels)

    def finish(self, x, labels):
        """The blocks and the output, from the first layer's input on."""
        for block in self.blocks:
            x = block(x)
        logits = self.out(self.norm(x)) @ self.embedding.weight.T
        loss = None
        if labels is not None:
            loss = nn.functional.cross_entropy(logits.flatten(0, 1), labels.flatten())
        return CausalLMOutput(loss=loss, logits=logits)


def english(core: Tokenizer) -> Tokenizer:
    """Lower-case words with an optional apostrophe part. Anything holding a digit,
    an address or a tag is dropped whole."""
    core.normalizer = normalizers.Sequence(
        [
            normalizers.Lowercase(),
            normalizers.Replace("’", "'"),
            normalizers.Replace(Regex(r"\S*(?:@|https?:|www\.|\d)\S*|<[^>]*>"), " "),
        ]
    )
    core.pre_tokenizer = pre_tokenizers.Split(Regex("[a-z]+(?:'[a-z]+)?"), "removed", invert=True)
    return core


def tokenizer(words: Path = SHIPPED / "words.txt") -> PreTrainedTokenizerFast:
    """Lower-case words with an optional apostrophe part. Anything holding a digit,
    an address or a tag is dropped whole. Word 0 stands for every unknown word."""
    vocab = {word: i for i, word in enumerate(words.read_text().splitlines())}
    unknown = next(iter(vocab))
    core = english(Tokenizer(models.WordLevel(vocab, unk_token=unknown)))
    return PreTrainedTokenizerFast(tokenizer_object=core, unk_token=unknown, pad_token=unknown)


def words(tok: PreTrainedTokenizerFast, text: str) -> list[str]:
    core = tok.backend_tokenizer
    return [w for w, _ in core.pre_tokenizer.pre_tokenize_str(core.normalizer.normalize_str(text))]


def score(model: NextWordModel, tok: PreTrainedTokenizerFast, lines: list[str]) -> dict[str, float]:
    """Top-1, top-3 and cross-entropy of the next word at every position of held-out
    lines, over known targets. Unknown words are never offered, so they never score."""
    length = model.config.context
    rows, last, gold, unknown = [], [], [], 0
    for line in lines:
        ids = tok.convert_tokens_to_ids(line.split())
        for i in range(1, len(ids)):
            if ids[i] == 0:
                unknown += 1
                continue
            before = ids[max(0, i - length) : i]
            rows.append(before + [0] * (length - len(before)))
            last.append(len(before) - 1)
            gold.append(ids[i] - 1)
    total = torch.zeros(3, dtype=torch.float64)
    model.eval()
    with torch.no_grad():
        for at in range(0, len(rows), 1024):
            x = torch.tensor(rows[at : at + 1024], device=model.device)
            y = torch.tensor(gold[at : at + 1024], device=model.device)
            pick = torch.arange(len(x), device=model.device)
            known = model(x).logits[pick, torch.tensor(last[at : at + 1024])][:, 1:]
            rank = (known > known[pick, y][:, None]).sum(1)
            loss = nn.functional.cross_entropy(known, y, reduction="sum")
            total += torch.stack([(rank == 0).sum(), (rank < 3).sum(), loss]).cpu().double()
    n = len(rows)
    top1, top3, ce = (total / n).tolist()
    return {"top1": top1, "top3": top3, "ce": ce, "top3_all": top3 * n / (n + unknown), "n": n}
