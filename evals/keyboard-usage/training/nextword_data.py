# /// script
# requires-python = ">=3.11"
# dependencies = ["datasets", "numpy", "tokenizers", "torch", "transformers>=5.27"]
# ///
"""Prepare the next-word training text as `datasets` datasets of word ids.

Each source becomes one dataset of whole messages, saved under
`$BLURT_KEYBOARD_WORK/data/<name>`. Messages that appear in any evaluation set are
left out, and so are repeats within a group of sources. Also writes the two
held-out text files every other script scores on.
"""

from __future__ import annotations

import csv
import json
import re
import xml.etree.ElementTree as ElementTree
import zipfile
from collections.abc import Callable, Iterator

from datasets import Dataset, load_dataset

from nextword_model import REPO, WORK, tokenizer, words

CAP = 64
TOKENIZER = tokenizer()
IDS = TOKENIZER.get_vocab()
Message = tuple[str, set[str]]


def parquet(name: str, **options):
    return load_dataset("parquet", data_files=str(WORK / name), split="train", **options)


def clean(text: str) -> bool:
    return not re.search(r"\d|@|https?:|www\.|\.com|<|>", text.lower()) and len(text) <= 240


def held_out() -> set[str]:
    """Every evaluation message: Blended Skill Talk's validation and test splits,
    the phrase tests, and the typing study's prompts."""
    seen = set()
    for split in ("validation", "test"):
        lines = []
        for chat in parquet(f"bst-{split}.parquet", columns=["free_messages"]):
            lines += [
                " ".join(w) for m in chat["free_messages"] if len(w := words(TOKENIZER, m)) > 1
            ]
        (WORK / "scratch").mkdir(exist_ok=True)
        (WORK / "scratch" / f"{split}.txt").write_text("\n".join(lines) + "\n")
        seen.update(lines)
    for group in json.loads((REPO / "evals/keyboard-usage/phrases.json").read_text()).values():
        for item in group:
            seen.update(" ".join(words(TOKENIZER, item[k])) for k in ("keys", "target"))
    with (WORK / "ite/processed2020/english/sentences.csv").open() as file:
        seen.update(" ".join(words(TOKENIZER, row["SENTENCE"])) for row in csv.DictReader(file))
    return seen


def byu() -> Iterator[Message]:
    for chat in json.loads((WORK / "byu.json").read_bytes()).values():
        for turn in chat["messages"]:
            for message in turn:
                yield message["text"], set()


def persona() -> Iterator[Message]:
    with (WORK / "persona.txt").open() as file:
        for line in file:
            for part in line.split(" ", 1)[1].split("\t")[:2]:
                yield part.replace(" ' ", "'"), set()


def task() -> Iterator[Message]:
    train = {row[0] for row in csv.reader((WORK / "train.csv").read_text().splitlines())}
    for chat in json.loads((WORK / "tm.json").read_bytes()):
        if chat["conversation_id"] in train:
            for turn in chat["utterances"]:
                if turn["speaker"] == "USER":
                    yield turn["text"], set()


def soda() -> Iterator[Message]:
    for row in parquet("soda.parquet", columns=["dialogue", "speakers"], streaming=True):
        names = {name.lower() for name in row["speakers"] if name}
        for message in row["dialogue"]:
            yield message, names


def sms() -> Iterator[Message]:
    with zipfile.ZipFile(WORK / "en.zip") as archive:
        tree = ElementTree.parse(archive.open("smsCorpus_en_2015.03.09_all.xml"))
        for message in tree.iter("message"):
            yield message.findtext("text") or "", set()


def bst() -> Iterator[Message]:
    for chat in parquet("dl/bst-train.parquet", columns=["free_messages", "guided_messages"]):
        for message in chat["free_messages"] + chat["guided_messages"]:
            yield message, set()


def topical() -> Iterator[Message]:
    for chat in json.loads((WORK / "dl/topical-train.json").read_bytes()).values():
        for turn in chat["content"]:
            for sentence in re.split(r"(?<=[.!?])\s+", turn["message"]):
                yield sentence, set()


# Sources in one group do not repeat each other's messages.
GROUPS: list[list[Callable[[], Iterator[Message]]]] = [
    [byu, persona, task, soda],
    [sms],
    [bst, topical],
]


def prepare(source: Callable[[], Iterator[Message]], seen: set[str]) -> Dataset:
    rows = []
    for text, names in source():
        if not clean(text):
            continue
        # A speaker's name becomes an unknown word, so no name is learned from SODA.
        line = ["unknownword" if w in names else w for w in words(TOKENIZER, text)]
        key = " ".join(line)
        ids = [IDS.get(w, 0) for w in line]
        if len(line) < 2 or key in seen or ids.count(0) > 0.32 * len(ids):
            continue
        seen.add(key)
        rows.append(ids[:CAP])
    return Dataset.from_dict({"ids": rows})


if __name__ == "__main__":
    evaluation = held_out()
    for group in GROUPS:
        seen = evaluation.copy()
        for source in group:
            data = prepare(source, seen)
            data.save_to_disk(str(WORK / "data" / source.__name__))
            print(source.__name__, len(data), "messages", flush=True)
