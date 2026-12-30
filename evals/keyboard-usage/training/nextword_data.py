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
import multiprocessing
import re
import sys
import xml.etree.ElementTree as ElementTree
import zipfile
from collections.abc import Callable, Iterator

import numpy as np
import pyarrow as pa  # type: ignore[import-not-found]
from datasets import Dataset, load_dataset

from nextword_model import REPO, WORK, tokenizer, words

CAP = 64
# General English for the first training stage: the first pages of eight files of
# SmolLM-Corpus's educational web pages (ODC-BY), read from the Hub at a fixed
# revision, so it needs the network and no file in the working folder. About 3 GB is read.
WEB = "hf://datasets/HuggingFaceTB/smollm-corpus@3ba9d605774198c5868892d7a8deda78031a781f/fineweb-edu-dedup/train-{:05d}-of-00234.parquet"
WEB_FILES = 8
WEB_PAGES = 125_000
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
        (WORK / "scratch" / f"{split}.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")
        seen.update(lines)
    phrases_path = REPO / "evals/keyboard-usage/phrases.json"
    for group in json.loads(phrases_path.read_text(encoding="utf-8")).values():
        for item in group:
            seen.update(" ".join(words(TOKENIZER, item[k])) for k in ("keys", "target"))
    with (WORK / "ite/processed2020/english/sentences.csv").open(encoding="utf-8") as file:
        seen.update(" ".join(words(TOKENIZER, row["SENTENCE"])) for row in csv.DictReader(file))
    return seen


def byu() -> Iterator[Message]:
    for chat in json.loads((WORK / "byu.json").read_bytes()).values():
        for turn in chat["messages"]:
            for message in turn:
                yield message["text"], set()


def persona() -> Iterator[Message]:
    with (WORK / "persona.txt").open(encoding="utf-8") as file:
        for line in file:
            for part in line.split(" ", 1)[1].split("\t")[:2]:
                yield part.replace(" ' ", "'"), set()


def task() -> Iterator[Message]:
    train_text = (WORK / "train.csv").read_text(encoding="utf-8")
    train = {row[0] for row in csv.reader(train_text.splitlines())}
    for chat in json.loads((WORK / "tm.json").read_bytes()):
        if chat["conversation_id"] in train:
            for turn in chat["utterances"]:
                if turn["speaker"] == "USER":
                    yield turn["text"], set()


def soda() -> Iterator[Message]:
    # Nothing here is scored on SODA, so its validation and test splits are training text too.
    for name in ("soda.parquet", "soda-valid.parquet", "soda-test.parquet"):
        for row in parquet(name, columns=["dialogue", "speakers"], streaming=True):
            names = {name.lower() for name in row["speakers"] if name}
            for message in row["dialogue"]:
                yield message, names


def sms() -> Iterator[Message]:
    with zipfile.ZipFile(WORK / "en.zip") as archive:
        with archive.open("smsCorpus_en_2015.03.09_all.xml") as handle:
            tree = ElementTree.parse(handle)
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


def msc() -> Iterator[Message]:
    for chat in parquet("dl/msc.parquet", columns=["dialogue"], streaming=True):
        for message in chat["dialogue"]:
            yield message, set()


def web_file(index: int) -> tuple[list[str], np.ndarray, np.ndarray]:
    """One file's usable sentences: each one's text, all their word ids end to end,
    and each one's length. Runs in its own process."""
    pages = load_dataset("parquet", data_files=WEB.format(index), split="train", streaming=True)
    keys, ids, sizes = [], [], []
    for page in pages.take(WEB_PAGES):
        for sentence in re.split(r"(?<=[.!?])\s+|\n+", page["text"]):
            if found := usable(sentence, set()):
                keys.append(found[0])
                ids += found[1]
                sizes.append(len(found[1]))
    return keys, np.array(ids, dtype=np.int32), np.array(sizes, dtype=np.int64)


def pack_dataset(results, seen: set[str]) -> tuple[Dataset, int]:
    """Deduplicate chunked `(keys, ids, sizes)` batches and pack them into an Arrow Dataset."""
    values, lengths = [], []
    for keys, ids, sizes in results:
        keep = np.array([key not in seen and not seen.add(key) for key in keys], dtype=bool)  # type: ignore[func-returns-value]
        values.append(ids[np.repeat(keep, sizes)])
        lengths.append(sizes[keep])
    offsets = np.concatenate([[0], np.cumsum(np.concatenate(lengths))]).astype(np.int32)
    rows = pa.ListArray.from_arrays(offsets, np.concatenate(values))
    return Dataset(pa.table({"ids": rows})), int(offsets[-1])


def web(seen: set[str]) -> Dataset:
    """The web sentences, read and cleaned one file per process. There are tens of
    millions, so they are kept as flat arrays, never as a list of lists."""
    with multiprocessing.Pool(WEB_FILES) as pool:
        data, _ = pack_dataset(pool.imap(web_file, range(WEB_FILES)), seen)
    return data


# Sources in one group do not repeat each other's messages.
GROUPS: list[list[Callable[[], Iterator[Message]]]] = [
    [byu, persona, task, soda],
    [sms],
    [bst, topical],
    [msc],
]


def usable(text: str, names: set[str]) -> tuple[str, list[int]] | None:
    """A message's words joined, and their ids, if it is worth training on."""
    if not clean(text):
        return None
    # A speaker's name becomes an unknown word, so no name is learned from SODA.
    line = ["unknownword" if w in names else w for w in words(TOKENIZER, text)]
    ids = [IDS.get(w, 0) for w in line]
    if len(line) < 2 or ids.count(0) > 0.32 * len(ids):
        return None
    return " ".join(line), ids[:CAP]


def prepare(source: Callable[[], Iterator[Message]], seen: set[str]) -> Dataset:
    rows = []
    for text, names in source():
        found = usable(text, names)
        if found and found[0] not in seen:
            seen.add(found[0])
            rows.append(found[1])
    return Dataset.from_dict({"ids": rows})


if __name__ == "__main__":
    # With names, prepare only those sources' groups: `nextword_data.py web`.
    chosen = set(sys.argv[1:])
    evaluation = held_out()
    for group in GROUPS:
        if chosen and not chosen & {source.__name__ for source in group}:
            continue
        seen = evaluation.copy()
        for source in group:
            data = prepare(source, seen)
            data.save_to_disk(str(WORK / "data" / source.__name__))
            print(source.__name__, len(data), "messages", flush=True)
    if not chosen or "web" in chosen:
        data = web(evaluation.copy())
        data.save_to_disk(str(WORK / "data" / "web"))
        print("web", len(data), "messages", flush=True)
