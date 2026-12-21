# /// script
# requires-python = ">=3.11"
# dependencies = ["coremltools>=9", "numpy", "scikit-learn", "tokenizers", "torch", "transformers>=5.27"]
# ///
"""Convert a trained model to the compiled Core ML model the keyboard loads.

`coremltools` traces the PyTorch model, stores every weight matrix as a 6-bit
lookup table, and `xcrun coremlcompiler` compiles the package, so the keyboard
needs no weight format or forward pass of its own. Needs a Mac with Xcode.
"""

from __future__ import annotations

import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

import coremltools as ct
import numpy as np
import torch
from coremltools.optimize.coreml import OpPalettizerConfig, OptimizationConfig, palettize_weights

from nextword_model import WORK, NextWordModel, tokenizer

BITS = 6


class LastWord(torch.nn.Module):
    """One score for each word of the vocabulary, as the word after position `last`.
    Only that position goes through the output layers, and every shape is fixed."""

    def __init__(self, model: NextWordModel):
        super().__init__()
        self.model = model

    def forward(self, ids, last):
        model = self.model
        x = model.enter(model.embedding(ids) * 4.0)
        for block in model.blocks:
            x = block(x)
        chosen = x[0].index_select(0, last)
        return model.out(model.norm(chosen)) @ model.embedding.weight.T


def convert(module: torch.nn.Module, example: tuple, inputs: list, output: str, dest: Path):
    """Trace, compress and compile `module` to `dest`, a `.mlmodelc` folder.
    Returns the compressed model, which scores exactly as the keyboard will."""
    traced = torch.jit.trace(module.eval(), example)
    model = ct.convert(
        traced,
        inputs=inputs,
        outputs=[ct.TensorType(output, dtype=np.float32)],
        minimum_deployment_target=ct.target.iOS18,
        compute_units=ct.ComputeUnit.CPU_ONLY,
    )
    lookup = OptimizationConfig(global_config=OpPalettizerConfig(nbits=BITS, mode="kmeans"))
    model = palettize_weights(model, lookup)
    with tempfile.TemporaryDirectory() as scratch:
        package = Path(scratch) / (dest.stem + ".mlpackage")
        model.save(str(package))
        subprocess.run(
            ["xcrun", "coremlcompiler", "compile", package, scratch],
            check=True,
            capture_output=True,
        )
        shutil.copytree(package, dest.with_suffix(".mlpackage"), dirs_exist_ok=True)
        shutil.rmtree(dest, ignore_errors=True)
        shutil.move(Path(scratch) / dest.name, dest)
    return model


def next_word(model: NextWordModel, dest: Path):
    length = model.config.context
    example = (torch.zeros(1, length, dtype=torch.long), torch.tensor([0]))
    inputs = [
        ct.TensorType("ids", shape=(1, length), dtype=np.int32),
        ct.TensorType("last", shape=(1,), dtype=np.int32),
    ]
    return convert(LastWord(model), example, inputs, "scores", dest)


def agreement(model: NextWordModel, compiled, lines: list[str]) -> dict[str, float]:
    """Top-3 of the compiled model on held-out lines, and how often its first word
    is the trained model's first word."""
    words, length = tokenizer(), model.config.context
    hit = same = total = 0
    for line in lines:
        ids = words.convert_tokens_to_ids(line.split())
        for i in range(1, len(ids)):
            if ids[i] == 0:
                continue
            before = ids[max(0, i - length) : i]
            row = np.array([before + [0] * (length - len(before))], dtype=np.int32)
            last = np.array([len(before) - 1], dtype=np.int32)
            # Copy the scores: Core ML may reuse the output's memory.
            got = np.array(compiled.predict({"ids": row, "last": last})["scores"]).ravel()[1:]
            with torch.no_grad():
                want = model(torch.from_numpy(row).long()).logits[0, last[0], 1:]
            hit += ids[i] - 1 in np.argsort(-got)[:3]
            same += int(got.argmax()) == int(want.argmax())
            total += 1
    return {"top3": hit / total, "same_first_word": same / total, "n": total}


if __name__ == "__main__":
    run = WORK / "runs" / sys.argv[1]
    trained = NextWordModel.from_pretrained(run).eval()
    compiled = next_word(trained, run / "nextword.mlmodelc")
    size = sum(f.stat().st_size for f in (run / "nextword.mlmodelc").rglob("*") if f.is_file())
    print("bytes", size)
    held_out = (WORK / "scratch/validation.txt").read_text().splitlines()[:300]
    print({k: round(v, 4) for k, v in agreement(trained, compiled, held_out).items()})
