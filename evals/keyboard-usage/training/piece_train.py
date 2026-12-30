"""Train the piece model. Same recipe and Trainer settings as
nextword_train.py; `--typed` is the share of words shown with letters typed."""

from __future__ import annotations

import argparse
import random

import torch
from datasets import Dataset

from nextword_model import WORK
from nextword_train import (
    SELECT,
    Messages,
    NextWordTrainer,
    add_common_args,
    finish_training,
    training_arguments,
)
from piece_model import Noise, PieceConfig, PieceModel, Pieces, score, windows


class PieceTrainer(NextWordTrainer):
    pieces: Pieces

    def evaluate(self, *_, **__):
        result = score(self.model, self.pieces, self.eval_dataset["text"])
        # What the bar shows after a space, and what it shows two letters in.
        result["select"] = (
            -3 * result["top3"] - result["top1"] - result["two_top1"] - result["slip_top1"]
        )
        return self.report(result)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    add_common_args(parser)
    parser.add_argument("--typed", type=float, default=0.5)
    parser.add_argument("--workers", type=int, default=8 if torch.cuda.is_available() else 0)
    parser.add_argument(
        "--slip", type=float, default=0.3, help="share of typed words with an error"
    )
    parser.add_argument(
        "--whole", type=float, default=0.4, help="share of typed words typed to the end"
    )
    parser.add_argument("--noise", help="a file of real typing errors, under the working folder")
    parser.add_argument("--letter-size", type=int, default=32)
    parser.add_argument("--wide", type=int, default=3, help="the feed-forward layer, in widths")
    parser.add_argument("--kv-heads", type=int, default=0)
    parser.add_argument("--act", default="relu")
    parser.add_argument("--norm", default="layer")
    parser.add_argument("--qk-norm", action="store_true")
    parser.add_argument("--gate", action="store_true")
    parser.add_argument("--layers", type=int, default=4)
    parser.add_argument("--width", type=int, default=256)
    args = parser.parse_args()

    out = WORK / "runs" / args.out
    start = WORK / "runs" / args.init if args.init else None
    model = (
        PieceModel.from_pretrained(start)
        if start
        else PieceModel(
            PieceConfig(
                num_hidden_layers=args.layers,
                hidden_size=args.width,
                intermediate_size=args.wide * args.width,
                letter_size=args.letter_size,
                kv_heads=args.kv_heads,
                act=args.act,
                norm=args.norm,
                qk_norm=args.qk_norm,
                gate=args.gate,
            )
        )
    )
    Noise.slip, Noise.whole = args.slip, args.whole
    if args.noise:
        Noise.load(WORK / args.noise)
    pieces = Pieces()
    lines = (WORK / "scratch/validation.txt").read_text().splitlines()
    trainer = PieceTrainer(
        model=model,
        args=training_arguments(
            out,
            args,
            dataloader_num_workers=args.workers,
            dataloader_persistent_workers=args.workers > 0,
        ),
        train_dataset=Messages([f"p-{name}" for name in args.mix.split()]),
        eval_dataset=Dataset.from_dict({"text": lines[:SELECT]}),
        data_collator=windows(model.config.context, pieces, args.typed),
    )
    trainer.pieces = pieces
    random.seed(args.seed)
    trainer.train()
    finish_training(trainer, out, PieceModel)
    test = (WORK / "scratch/test.txt").read_text().splitlines()
    print("test", {k: round(v, 4) for k, v in score(trainer.model, pieces, test).items()})


if __name__ == "__main__":
    main()
