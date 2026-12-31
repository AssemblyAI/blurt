# /// script
# requires-python = ">=3.11"
# dependencies = ["accelerate", "datasets", "numpy", "tokenizers", "torch", "transformers>=5.27"]
# ///
"""Train the next-word model with `transformers.Trainer`.

Every step draws whole messages from a mix of sources and cuts a fresh 13-word
window from each: half start the message, as typing in the keyboard does. The
checkpoint kept as `best` is the one that scores best on held-out messages.
"""

from __future__ import annotations

import argparse
import random

import numpy as np
import torch
from datasets import Dataset, load_from_disk
from transformers import Trainer, TrainingArguments

from nextword_model import WORK, NextWordConfig, NextWordModel, score, tokenizer

SELECT = 2800
IGNORE = -100


class Messages(torch.utils.data.Dataset):
    """The prepared datasets of a mix as one flat array of word ids in memory.
    Picking a random message out of millions is far faster here than through Arrow."""

    def __init__(self, names: list[str]):
        tokens, ends, base = [], [], 0
        for name in names:
            ids = load_from_disk(str(WORK / "data" / name)).data.column("ids").combine_chunks()
            tokens.append(ids.values.to_numpy().astype(np.int32))
            ends.append(ids.offsets.to_numpy()[1:].astype(np.int64) + base)
            base += len(tokens[-1])
        self.tokens = np.concatenate(tokens)
        self.ends = np.concatenate(ends)
        self.starts = np.concatenate([[0], self.ends[:-1]])

    def __len__(self):
        return len(self.ends)

    def __getitem__(self, row):
        return {"ids": self.tokens[self.starts[row] : self.ends[row]].tolist()}


def windows(context: int):
    def collate(rows):
        inputs, labels = [], []
        for row in rows:
            ids = row["ids"]
            slack = max(0, len(ids) - context - 1)
            start = 0 if random.random() < 0.5 else random.randint(0, slack)
            piece = ids[start : start + context + 1]
            pad = context + 1 - len(piece)
            # An unknown word is read as context but never a target.
            inputs.append(piece[:-1] + [0] * pad)
            labels.append([t or IGNORE for t in piece[1:]] + [IGNORE] * pad)
        return {"input_ids": torch.tensor(inputs), "labels": torch.tensor(labels)}

    return collate


class NextWordTrainer(Trainer):
    """Scores every position of the held-out lines in place of the usual loss pass,
    so the checkpoint is chosen on what the keyboard shows: the top three words."""

    def evaluate(self, *_, **__):
        result = score(self.model, self.processing_class, self.eval_dataset["text"])
        result["select"] = result["ce"] - 3 * result["top3"] - result["top1"]
        return self.report(result)

    def report(self, result: dict[str, float]) -> dict[str, float]:
        metrics = {f"eval_{k}": v for k, v in result.items()}
        self.log(metrics)
        self.callback_handler.on_evaluate(self.args, self.state, self.control, metrics)
        return metrics


def add_common_args(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("out", help="run folder, under the working folder's runs/")
    parser.add_argument("--mix", required=True, help="source names; repeat one to weight it")
    parser.add_argument("--steps", type=int, required=True)
    parser.add_argument("--lr", type=float, required=True)
    parser.add_argument("--eval-steps", type=int, required=True)
    parser.add_argument("--init", help="run folder to start from, e.g. base/last")
    parser.add_argument("--batch", type=int, default=256)
    parser.add_argument("--seed", type=int, default=20261221)


def training_arguments(out, args: argparse.Namespace, **extra) -> TrainingArguments:
    return TrainingArguments(
        output_dir=str(out),
        max_steps=args.steps,
        per_device_train_batch_size=args.batch,
        learning_rate=args.lr,
        weight_decay=0.015,
        # A cosine fall after a short warm-up, ending at 12% of the peak.
        lr_scheduler_type="cosine_with_min_lr",
        lr_scheduler_kwargs={"min_lr_rate": 0.12},
        warmup_steps=400,
        max_grad_norm=1.0,
        seed=args.seed,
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
        **extra,
    )


def finish_training(trainer: NextWordTrainer, out, model_cls) -> None:
    # `last` is where a later pass starts; `best` is the checkpoint to ship.
    trainer.save_model(str(out / "best"))
    last = max(out.glob("checkpoint-*"), key=lambda p: int(p.name.split("-")[1]))
    model_cls.from_pretrained(last).save_pretrained(out / "last")
    print("best", trainer.state.best_model_checkpoint, trainer.state.best_metric)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    add_common_args(parser)
    parser.add_argument(
        "--compile", action="store_true", help="compile the model with torch.compile"
    )
    args = parser.parse_args()

    out = WORK / "runs" / args.out
    start = WORK / "runs" / args.init if args.init else None
    model = NextWordModel.from_pretrained(start) if start else NextWordModel(NextWordConfig())
    data = Messages(args.mix.split())
    lines = (WORK / "scratch/validation.txt").read_text().splitlines()
    trainer = NextWordTrainer(
        model=model,
        args=training_arguments(out, args, torch_compile=args.compile),
        train_dataset=data,
        eval_dataset=Dataset.from_dict({"text": lines[:SELECT]}),
        data_collator=windows(model.config.context),
        processing_class=tokenizer(),
    )
    random.seed(args.seed)
    trainer.train()
    finish_training(trainer, out, type(model))


if __name__ == "__main__":
    main()
