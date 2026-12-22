"""Learn word pieces from the source text and prepare every source as
piece ids, keeping words that are not in the keyboard's word list.

    python3 piece_data.py            # tokenizer, then every source
    python3 piece_data.py byu sms    # only those sources' groups

Piece 0 stands for a word that must not be learned (a speaker's name) and piece 1
starts a message. A piece ending in </w> ends a word.
"""

from __future__ import annotations

import itertools
import multiprocessing
import os
import re
import sys

os.environ["TOKENIZERS_PARALLELISM"] = "false"

import numpy as np
import pyarrow as pa  # type: ignore[import-not-found]
from datasets import Dataset, load_dataset, load_from_disk
from tokenizers import Tokenizer, models, trainers

import nextword_data as old
from nextword_model import SHIPPED, WORK, english

SIZE = 8192
END = "</w>"
CAP = 96
CHUNK = 4000
# How many web sentences join the conversations in the last training stage.
LATE_WEB = 800_000
OUT = WORK / "pieces"
KNOWN = set(SHIPPED.joinpath("words.txt").read_text().splitlines()[1:])


def blank() -> Tokenizer:
    return english(Tokenizer(models.BPE(unk_token="<unk>", end_of_word_suffix=END)))


def load() -> Tokenizer:
    return Tokenizer.from_file(str(OUT / "tokenizer.json"))


def sample():
    """Text the pieces are learned from: every conversation source four times over,
    so the pieces suit what people type, then part of SODA and of the web pages."""
    chat = [old.byu, old.persona, old.task, old.sms, old.bst, old.topical, old.msc]
    for _ in range(4):
        for source in chat:
            for text, _ in source():
                if old.clean(text):
                    yield text
    for text, names in itertools.islice(old.soda(), 2_000_000):
        if old.clean(text):
            yield " ".join(w for w in text.split() if w.strip(".,!?'\"").lower() not in names)
    pages = load_dataset("parquet", data_files=old.WEB.format(0), split="train", streaming=True)
    for page in pages.take(20_000):
        for sentence in re.split(r"(?<=[.!?])\s+|\n+", page["text"]):
            if old.clean(sentence):
                yield sentence


def learn() -> None:
    core = blank()
    trainer = trainers.BpeTrainer(
        vocab_size=SIZE,
        special_tokens=["<unk>", "<s>"],
        end_of_word_suffix=END,
        show_progress=False,
    )
    core.train_from_iterator(sample(), trainer)
    OUT.mkdir(exist_ok=True)
    core.save(str(OUT / "tokenizer.json"))
    vocab = core.get_vocab()
    print(
        "pieces",
        len(vocab),
        "whole words",
        sum(p.endswith(END) and p[: -len(END)] in KNOWN for p in vocab),
        flush=True,
    )


TOK: Tokenizer | None = None


def encode(chunk: list[tuple[str, set[str]]]) -> tuple[list[str], np.ndarray, np.ndarray]:
    """Usable messages of a chunk: each one's words joined, all their piece ids end
    to end, and each one's length."""
    global TOK
    if TOK is None:
        TOK = load()
    chunk = [(text, names) for text, names in chunk if old.clean(text)]
    keys, ids, sizes = [], [], []
    for found, (_, names) in zip(TOK.encode_batch([text for text, _ in chunk]), chunk, strict=True):
        words, row, word, start, unknown = [], [], "", 0, 0
        for piece, token in zip(found.ids, found.tokens, strict=True):
            row.append(piece)
            if not token.endswith(END):
                word += token
                continue
            word += token[: -len(END)]
            # A speaker's name becomes the unknown piece, so no name is learned from SODA.
            if word in names:
                row[start:] = [0]
                word = "unknownword"
            unknown += word not in KNOWN
            words.append(word)
            word, start = "", len(row)
            if len(row) >= CAP:
                break
        del row[start:]
        if len(words) < 2 or unknown > 0.32 * len(words):
            continue
        keys.append(" ".join(words))
        ids += row
        sizes.append(len(row))
    return keys, np.array(ids, dtype=np.int32), np.array(sizes, dtype=np.int64)


def web_file(index: int):
    pages = load_dataset("parquet", data_files=old.WEB.format(index), split="train", streaming=True)
    parts: list = []
    chunk: list[tuple[str, set[str]]] = []
    for page in pages.take(old.WEB_PAGES):
        chunk += [(s, set()) for s in re.split(r"(?<=[.!?])\s+|\n+", page["text"])]
        if len(chunk) >= CHUNK:
            parts.append(encode(chunk))
            chunk = []
    parts.append(encode(chunk))
    return (
        [key for part in parts for key in part[0]],
        np.concatenate([part[1] for part in parts]),
        np.concatenate([part[2] for part in parts]),
    )


def chunks(source):
    rows = ((text, {n.lower() for n in names}) for text, names in source())
    while chunk := list(itertools.islice(rows, CHUNK)):
        yield chunk


def save(name: str, results, seen: set[str]) -> None:
    values, lengths = [], []
    for keys, ids, sizes in results:
        keep = np.array([key not in seen and not seen.add(key) for key in keys], dtype=bool)  # type: ignore[func-returns-value]
        values.append(ids[np.repeat(keep, sizes)])
        lengths.append(sizes[keep])
    offsets = np.concatenate([[0], np.cumsum(np.concatenate(lengths))]).astype(np.int32)
    data = Dataset(pa.table({"ids": pa.ListArray.from_arrays(offsets, np.concatenate(values))}))
    data.save_to_disk(str(WORK / "data" / f"p-{name}"))
    print(name, len(data), "messages", int(offsets[-1]), "pieces", flush=True)


if __name__ == "__main__":
    chosen = set(sys.argv[1:])
    if not (OUT / "tokenizer.json").exists():
        learn()
    evaluation = old.held_out()
    with multiprocessing.Pool(int(os.environ.get("PROCESSES", "8"))) as pool:
        for group in old.GROUPS:
            if chosen and not chosen & {source.__name__ for source in group}:
                continue
            seen = evaluation.copy()
            for source in group:
                save(source.__name__, pool.imap(encode, chunks(source)), seen)
        if not chosen or "web" in chosen:
            save("web", pool.imap(web_file, range(old.WEB_FILES)), evaluation.copy())
    if not chosen or "web" in chosen:
        # A share of the web text small enough to sit beside the conversations in the last stage.
        web = load_from_disk(str(WORK / "data" / "p-web")).shuffle(seed=1)
        web.select(range(LATE_WEB)).flatten_indices().save_to_disk(str(WORK / "data" / "p-web800k"))
