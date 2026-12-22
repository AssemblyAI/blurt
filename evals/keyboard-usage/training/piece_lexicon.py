"""Count how often each word appears in the training text, for the
keyboard's list of real words. Writes lexicon.tsv: word, count in web pages,
count in conversations.

  piece_lexicon.py [FILES 4] [PAGES 60000]"""

import collections
import multiprocessing
import re
import sys

from datasets import load_dataset

import nextword_data as old
from nextword_model import WORK

WORD = re.compile(r"[a-z]+(?:'[a-z]+)?")


def count(text: str, into: collections.Counter) -> None:
    into.update(WORD.findall(text.lower().replace("’", "'")))


def web(job: tuple[int, int]) -> collections.Counter:
    index, pages = job
    found: collections.Counter = collections.Counter()
    data = load_dataset("parquet", data_files=old.WEB.format(index), split="train", streaming=True)
    for page in data.take(pages):
        count(page["text"], found)
    return found


if __name__ == "__main__":
    files = int(sys.argv[1]) if len(sys.argv) > 1 else 4
    pages = int(sys.argv[2]) if len(sys.argv) > 2 else 60_000
    pagewise: collections.Counter = collections.Counter()
    with multiprocessing.Pool(files) as pool:
        for found in pool.imap(web, [(i, pages) for i in range(files)]):
            pagewise.update(found)
    chat: collections.Counter = collections.Counter()
    for source in (
        old.byu,
        old.persona,
        old.task,
        old.sms,
        old.bst,
        old.topical,
        old.msc,
        old.soda,
    ):
        for text, _ in source():
            count(text, chat)
    with (WORK / "lexicon.tsv").open("w") as out:
        for word in sorted(set(pagewise) | set(chat), key=lambda w: -(pagewise[w] + chat[w])):
            if pagewise[word] + chat[word] >= 3:
                out.write(f"{word}\t{pagewise[word]}\t{chat[word]}\n")
    print(sum(pagewise.values()), "web words", sum(chat.values()), "chat words")
