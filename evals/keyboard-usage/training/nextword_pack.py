# /// script
# requires-python = ">=3.11"
# dependencies = ["numpy", "tokenizers", "torch", "transformers>=5.27"]
# ///
"""Pack a trained next-word model into the file the keyboard reads, and score it.

The file is a safetensors container. Each matrix is stored as small integer
codes with a scale and an offset per 64 weights: 6 bits for the 2,048 most
common word vectors, 3 for the rest, 5 for everything else. `unpack` expands a
packed file to the floats `NextWordCPU.swift` computes, so the scores printed
here are the shipped model's.

Usage: nextword_pack.py RUN, e.g. `chat/best`. Writes RUN/nextword.safetensors.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

import numpy as np
import torch

from nextword_model import WORK, NextWordModel, score, tokenizer

GROUP = 64
COMMON = 2048


def quantize(weights: np.ndarray, bits: int):
    """Codes, scales and offsets, refitted a few times to cut the rounding error."""
    weights = weights.astype(np.float32)
    x = weights.reshape(-1, GROUP)
    top = (1 << bits) - 1
    bias = x.min(1, keepdims=True)
    scale = np.maximum(x.max(1, keepdims=True) - bias, 1e-6) / top
    for _ in range(6):
        q = np.clip(np.rint((x - bias) / scale), 0, top)
        c = q - q.mean(1, keepdims=True)
        scale = (x * c).sum(1, keepdims=True) / np.maximum(1.0, (c * c).sum(1, keepdims=True))
        bias = (x - scale * q).mean(1, keepdims=True)
    ones = np.unpackbits(q.astype(np.uint8).reshape(-1, 1), axis=1, bitorder="little")[:, :bits]
    codes = np.packbits(ones, bitorder="little").view("<u4").reshape(weights.shape[0], -1)
    rows = weights.shape[0]
    return codes, scale.reshape(rows, -1), bias.reshape(rows, -1)


def pack(model: NextWordModel, dest: Path) -> int:
    payload = bytearray()
    table: dict[str, dict] = {
        "__metadata__": {
            "architecture": "blurt-causal-v2",
            "context": str(model.config.context),
            "bits": "5",
            "embedding_bits": "6",
            "tail_bits": "3",
            "width": str(model.config.hidden_size),
        }
    }

    def put(name, array, kind="F16"):
        array = array.astype("<f2" if kind == "F16" else "<u4")
        start = len(payload)
        payload.extend(array.tobytes())
        table[name] = {"dtype": kind, "shape": array.shape, "data_offsets": [start, len(payload)]}

    def encoded(name, weights, bits):
        codes, scales, biases = quantize(weights, bits)
        put(name, codes, "U32")
        put(name + ".scales", scales)
        put(name + ".biases", biases)

    for name, tensor in model.state_dict().items():
        weights = tensor.cpu().numpy()
        if name == "embedding.weight":
            encoded(name, weights[:COMMON], 6)
            encoded("embedding.tail", weights[COMMON:], 3)
        elif weights.ndim == 1 or name.endswith(".relative"):
            put(name, weights.flatten())
        else:
            encoded(name, weights, 5)
    head = json.dumps(table, separators=(",", ":")).encode()
    head += b" " * (-len(head) % 8)
    dest.write_bytes(len(head).to_bytes(8, "little") + head + payload)
    return dest.stat().st_size


def unpack(path: Path) -> dict[str, torch.Tensor]:
    blob = path.read_bytes()
    start = 8 + int.from_bytes(blob[:8], "little")
    table = json.loads(blob[8:start])
    bits = {"embedding.weight": 6, "embedding.tail": 3}

    def raw(name, kind):
        a, b = table[name]["data_offsets"]
        return np.frombuffer(blob[start + a : start + b], kind)

    out = {}
    for name, spec in table.items():
        if name == "__metadata__" or name.endswith((".scales", ".biases")):
            continue
        if spec["dtype"] == "U32":
            width = bits.get(name, 5)
            ones = np.unpackbits(raw(name, np.uint8), bitorder="little").reshape(-1, width)
            codes = (ones @ (1 << np.arange(width))).astype("f").reshape(-1, GROUP)
            scale = raw(name + ".scales", "<f2").astype("f").reshape(-1, 1)
            bias = raw(name + ".biases", "<f2").astype("f").reshape(-1, 1)
            out[name] = (codes * scale + bias).reshape(spec["shape"][0], -1)
        else:
            out[name] = raw(name, "<f2").astype("f")
    out["embedding.weight"] = np.vstack([out["embedding.weight"], out.pop("embedding.tail")])
    context = int(table["__metadata__"]["context"])
    return {
        name: torch.from_numpy(w.reshape(-1, context) if name.endswith(".relative") else w.copy())
        for name, w in out.items()
    }


if __name__ == "__main__":
    run = WORK / "runs" / sys.argv[1]
    model = NextWordModel.from_pretrained(run)
    words = tokenizer()
    packed = NextWordModel(model.config)
    print("bytes", pack(model, run / "nextword.safetensors"))
    packed.load_state_dict(unpack(run / "nextword.safetensors"))
    for split in ("validation", "test"):
        lines = (WORK / "scratch" / f"{split}.txt").read_text().splitlines()
        for kind, scored in (("float", model), ("packed", packed)):
            print(split, kind, {k: round(v, 4) for k, v in score(scored, words, lines).items()})
