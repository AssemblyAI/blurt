# /// script
# requires-python = ">=3.11"
# dependencies = ["numpy", "tokenizers", "torch", "transformers>=5.27"]
# ///
"""Score saved next-word checkpoints on a held-out file.

    python3 nextword_score.py chat/best soda/last
    python3 nextword_score.py chat/best --lines validation

Each run folder is under the working folder's `runs/`. The test file plays no part
in choosing a checkpoint, so its numbers are the ones to quote.
"""

from __future__ import annotations

import argparse

import torch

from nextword_model import WORK, NextWordModel, score, tokenizer


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("runs", nargs="+", help="run folders, e.g. chat/best")
    parser.add_argument("--lines", default="test", choices=["test", "validation"])
    args = parser.parse_args()
    lines = (WORK / "scratch" / f"{args.lines}.txt").read_text().splitlines()
    device = "cuda" if torch.cuda.is_available() else "cpu"
    for run in args.runs:
        model = NextWordModel.from_pretrained(WORK / "runs" / run).to(device)
        found = score(model, tokenizer(), lines)
        print(f"{run}: top-3 {found['top3']:.4f} top-1 {found['top1']:.4f} ce {found['ce']:.4f}")


if __name__ == "__main__":
    main()
