"""How people mistype on a phone, counted from the training fold of the typing study
(`MostLime/typing37k-clean`): the misspellings seen of each word, and how often a single
slip is a wrong key, a swap, a missed letter or an added one. Writes `noise.json` to the
working folder; `piece_train.py --noise noise.json` draws its typed letters from it. The
dev and test folds the benchmarks score on are never read. Needs `PYTHONPATH=../benchmarks`."""

import collections
import json
import re

import public_benchmarks as pb

WORD = re.compile(r"[a-z']+$")
# Misspellings kept per word, and the most one much-typed sentence may count for.
KEPT, HEAVIEST = 40, 20


def slip(typed: str, gold: str) -> tuple[int, str, str] | None:
    """The single slip that turns `gold` into `typed`: its kind (0 a wrong key, 1 a swap,
    2 a missed letter, 3 an added one), the letter aimed for and the letter struck."""
    if len(typed) == len(gold):
        off = [i for i in range(len(gold)) if typed[i] != gold[i]]
        if len(off) == 1:
            return 0, gold[off[0]], typed[off[0]]
        swapped = len(off) == 2 and off[1] == off[0] + 1
        if swapped and typed[off[0]] == gold[off[1]] and typed[off[1]] == gold[off[0]]:
            return 1, "", ""
    elif len(typed) == len(gold) - 1:
        if any(gold[:i] + gold[i + 1 :] == typed for i in range(len(gold))):
            return 2, "", ""
    elif len(typed) == len(gold) + 1:
        added = [i for i in range(len(typed)) if typed[:i] + typed[i + 1 :] == gold]
        if added:
            return 3, "", typed[added[0]]
    return None


def main() -> None:
    seen: dict[str, list[str]] = collections.defaultdict(list)
    kinds = [0.0, 0.0, 0.0, 0.0]
    swaps: dict[str, collections.Counter[str]] = collections.defaultdict(collections.Counter)
    extra: collections.Counter[str] = collections.Counter()
    single = far = 0.0
    for row in pb.rows(pb.fetch(pb.T37K, "data/typing37k_clean.jsonl")):
        if row["status"] == "removed" or pb.fold(row["sentence_id"]) != "train":
            continue
        if len(row["typed_words"]) != len(row["gold_words"]):
            continue
        weight = min(row["count"], HEAVIEST)
        for typed, gold, alts in zip(
            row["typed_words"], row["gold_words"], row["gold_alts"], strict=False
        ):
            t, g = pb.plain(typed), pb.plain(gold)
            right = t == g or t in {pb.plain(a) for a in alts}
            if right or not WORD.match(t) or not WORD.match(g):
                continue
            if len(seen[g]) < KEPT and abs(len(t) - len(g)) <= 2:
                seen[g].append(t)
            found = slip(t, g)
            if found is None:
                far += weight
                continue
            kind, aimed, struck = found
            single += weight
            kinds[kind] += weight
            if kind == 0:
                swaps[aimed][struck] += weight
            elif kind == 3:
                extra[struck] += weight
    total = sum(kinds)
    twice = far / (far + single)
    out = {
        "seen": seen,
        "kinds": [kind / total for kind in kinds],
        "swaps": swaps,
        "extra": extra,
        "twice": twice,
    }
    (pb.WORK / "noise.json").write_text(json.dumps(out))
    print(
        "words",
        len(seen),
        "kinds",
        [round(kind / total, 3) for kind in kinds],
        "twice",
        round(twice, 3),
    )


if __name__ == "__main__":
    main()
