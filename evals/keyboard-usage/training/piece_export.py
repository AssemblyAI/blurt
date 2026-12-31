"""Convert a piece model to the compiled Core ML model the keyboard loads.
The model answers with the log-probability of every next piece."""

from __future__ import annotations

import argparse
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

import coremltools as ct
import numpy as np
import torch
from coremltools.optimize.coreml import (
    OpLinearQuantizerConfig,
    OpPalettizerConfig,
    OptimizationConfig,
    linear_quantize_weights,
    palettize_weights,
)

from nextword_model import WORK
from piece_model import LETTERS, PieceModel


class Last(torch.nn.Module):
    def __init__(self, model):
        super().__init__()
        self.model = model

    def forward(self, ids, letters, last):
        logits = self.model(ids, letters=letters).logits[0]
        return torch.log_softmax(logits.index_select(0, last), -1)


RUN_NAME_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.-]*(?:/[A-Za-z0-9][A-Za-z0-9_.-]*)*")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run", help="Checkpoint name under $BLURT_KEYBOARD_WORK/runs/")
    parser.add_argument(
        "--quant",
        choices=["int8", "6bit"],
        default="int8",
        help="Weight compression: per-channel symmetric int8 (default) or 6-bit k-means palettization",
    )
    args = parser.parse_args()
    run_name = args.run
    if not RUN_NAME_RE.fullmatch(run_name) or ".." in run_name:
        sys.exit(f"invalid run name: {run_name!r}")
    runs_root = (WORK / "runs").resolve()
    run = (runs_root / run_name).resolve()
    if not run.is_relative_to(runs_root):
        sys.exit(f"invalid run name: {run_name!r}")
    model = PieceModel.from_pretrained(run).eval()
    n = model.config.context
    example = (
        torch.zeros(1, n, dtype=torch.int32),
        torch.zeros(1, n, LETTERS, dtype=torch.int32),
        torch.zeros(1, dtype=torch.int32),
    )
    traced = torch.jit.trace(Last(model), example, check_trace=False)
    package = ct.convert(
        traced,
        inputs=[
            ct.TensorType("ids", shape=(1, n), dtype=np.int32),
            ct.TensorType("letters", shape=(1, n, LETTERS), dtype=np.int32),
            ct.TensorType("last", shape=(1,), dtype=np.int32),
        ],
        outputs=[ct.TensorType("scores")],
        minimum_deployment_target=ct.target.iOS18,
        compute_units=ct.ComputeUnit.CPU_ONLY,
    )
    if args.quant == "int8":
        package = linear_quantize_weights(
            package,
            OptimizationConfig(
                global_config=OpLinearQuantizerConfig(
                    mode="linear_symmetric", dtype="int8", granularity="per_channel"
                )
            ),
        )
    else:
        package = palettize_weights(
            package, OptimizationConfig(global_config=OpPalettizerConfig(nbits=6, mode="kmeans"))
        )
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "nextpiece.mlpackage"
        package.save(str(path))
        subprocess.run(
            ["xcrun", "coremlcompiler", "compile", str(path), folder],
            check=True,
            capture_output=True,
        )
        target = run / "nextpiece.mlmodelc"
        staged = run / ".nextpiece.mlmodelc.new"
        backup = run / ".nextpiece.mlmodelc.old"
        shutil.rmtree(staged, ignore_errors=True)
        shutil.rmtree(backup, ignore_errors=True)
        shutil.move(str(Path(folder) / "nextpiece.mlmodelc"), staged)
        if target.exists():
            target.rename(backup)
        try:
            staged.rename(target)
        except OSError:
            if backup.exists() and not target.exists():
                backup.rename(target)
            shutil.rmtree(staged, ignore_errors=True)
            raise
        shutil.rmtree(backup, ignore_errors=True)
    compiled = ct.models.CompiledMLModel(
        str(run / "nextpiece.mlmodelc"), compute_units=ct.ComputeUnit.CPU_ONLY
    )
    ids = np.zeros((1, n), dtype=np.int32)
    ids[0, :3] = [1, 40, 90]
    letters = np.zeros((1, n, LETTERS), dtype=np.int32)
    letters[0, 2, :2] = [20, 8]
    got = compiled.predict({"ids": ids, "letters": letters, "last": np.array([2], dtype=np.int32)})[
        "scores"
    ][0]
    with torch.no_grad():
        want = torch.log_softmax(
            model(torch.from_numpy(ids).long(), letters=torch.from_numpy(letters).long()).logits[
                0, 2
            ],
            -1,
        ).numpy()
    size = sum(f.stat().st_size for f in (run / "nextpiece.mlmodelc").rglob("*") if f.is_file())
    print(
        "bytes",
        size,
        "same first piece",
        int(got.argmax()) == int(want.argmax()),
        "largest gap in top 20",
        float(np.abs(got - want)[np.argsort(-want)[:20]].max()),
    )
