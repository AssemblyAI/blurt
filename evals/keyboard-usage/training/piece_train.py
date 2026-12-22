"""Train the piece model. Same recipe and Trainer settings as
nextword_train.py; `--typed` is the share of words shown with letters typed."""

from __future__ import annotations

import argparse
import random

import torch
from datasets import Dataset
from transformers import TrainingArguments

from nextword_model import WORK
from nextword_train import SELECT, Messages, NextWordTrainer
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
    parser.add_argument("out")
    parser.add_argument("--mix", required=True)
    parser.add_argument("--steps", type=int, required=True)
    parser.add_argument("--lr", type=float, required=True)
    parser.add_argument("--eval-steps", type=int, required=True)
    parser.add_argument("--init")
    parser.add_argument("--batch", type=int, default=256)
    parser.add_argument("--typed", type=float, default=0.5)
    parser.add_argument("--workers", type=int, default=8 if torch.cuda.is_available() else 0)
    parser.add_argument("--seed", type=int, default=20261221)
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
        args=TrainingArguments(
            output_dir=str(out),
            max_steps=args.steps,
            per_device_train_batch_size=args.batch,
            learning_rate=args.lr,
            weight_decay=0.015,
            lr_scheduler_type="cosine_with_min_lr",
            lr_scheduler_kwargs={"min_lr_rate": 0.12},
            warmup_steps=400,
            max_grad_norm=1.0,
            seed=args.seed,
            dataloader_num_workers=args.workers,
            dataloader_persistent_workers=args.workers > 0,
            logging_steps=1000,
            eval_strategy="steps",
            eval_steps=args.eval_steps,
            save_steps=args.eval_steps,
            save_total_limit=2,
            load_best_model_at_end=True,
            metric_for_best_model="select",
            greater_is_better=False,
            remove_unused_columns=False,
            report_to="none",
        ),
        train_dataset=Messages([f"p-{name}" for name in args.mix.split()]),
        eval_dataset=Dataset.from_dict({"text": lines[:SELECT]}),
        data_collator=windows(model.config.context, pieces, args.typed),
    )
    trainer.pieces = pieces
    random.seed(args.seed)
    trainer.train()
    trainer.save_model(str(out / "best"))
    last = max(out.glob("checkpoint-*"), key=lambda p: int(p.name.split("-")[1]))
    PieceModel.from_pretrained(last).save_pretrained(out / "last")
    print("best", trainer.state.best_model_checkpoint, trainer.state.best_metric)
    test = (WORK / "scratch/test.txt").read_text().splitlines()
    print("test", {k: round(v, 4) for k, v in score(trainer.model, pieces, test).items()})


if __name__ == "__main__":
    main()
