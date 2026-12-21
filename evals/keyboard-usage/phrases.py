"""Score paired iPhone keyboard traces, with one full field value per Space tap."""

import argparse
import json
import math
from collections.abc import Iterable
from dataclasses import dataclass
from pathlib import Path

CORPUS = Path(__file__).with_name("phrases.json")
Trace = tuple[str, ...]


@dataclass(frozen=True)
class Sample:
    group: str
    keys: str
    target: str


def corpus(split: str) -> list[Sample]:
    return [Sample(**row) for row in json.loads(CORPUS.read_text())[split]]


def read_traces(
    lines: Iterable[str], split: str, keyboard: str, samples: list[Sample], *, timing: bool = False
) -> dict[str, Trace]:
    metric = "SPACE_NS" if timing else "PHRASE"
    prefix = f"{metric}|{split}|{keyboard}|"
    result: dict[str, Trace] = {}
    for line in lines:
        # Swift Testing can prefix the first console record with zero-width spaces.
        line = line.lstrip("\u200b")
        if not line.startswith(prefix):
            continue
        keys, *trace, end = line.removeprefix(prefix).rstrip("\r\n").split("|")
        if keys in result:
            raise ValueError(f"Duplicate {keyboard} trace for {keys!r}")
        valid = all(int(t) > 0 for t in trace) if timing else all(t.endswith(" ") for t in trace)
        if end or len(trace) != len(keys.split()) or not valid:
            raise ValueError(f"Incomplete {keyboard} trace for {keys!r}")
        result[keys] = tuple(trace)
    mismatch = result.keys() ^ {s.keys for s in samples}
    if mismatch:
        raise ValueError(f"{keyboard} inputs differ from {split} corpus: {sorted(mismatch)}")
    return result


def latency(apple: dict[str, Trace], blurt: dict[str, Trace]) -> bool:
    """No rounding or outlier removal for the pass/fail decision."""

    def times(traces: dict[str, Trace]) -> list[int]:
        return sorted(int(t) for values in traces.values() for t in values)

    reference, candidate = times(apple), times(blurt)
    print(f"Space dispatch to host edit, {len(reference)} taps each (includes automation)")
    passed = True
    for percentile in (50, 95):
        index = math.ceil(len(reference) * percentile / 100) - 1
        a, b = reference[index], candidate[index]
        print(
            f"p{percentile} Apple {a / 1e6:.2f} ms, Blurt {b / 1e6:.2f} ms, delta {(b - a) / 1e6:+.2f} ms"
        )
        passed &= b <= a
    return passed


def revisions(trace: Trace) -> set[int]:
    """Steps where committing another word also changed previously committed text."""
    return {i for i in range(1, len(trace)) if not trace[i].startswith(trace[i - 1])}


@dataclass
class Score:
    phrases: int = 0
    steps: int = 0
    matching_steps: int = 0
    matching_traces: int = 0
    matching_finals: int = 0
    apple_exact: int = 0
    candidate_exact: int = 0
    wins: int = 0
    losses: int = 0
    apple_revisions: int = 0
    candidate_revisions: int = 0
    matching_revisions: int = 0
    apple_untouched: int = 0
    candidate_untouched: int = 0

    def add(self, sample: Sample, apple: Trace, candidate: Trace) -> None:
        self.phrases += 1
        self.steps += len(apple)
        self.matching_steps += sum(a == b for a, b in zip(apple, candidate, strict=True))
        self.matching_traces += apple == candidate
        self.matching_finals += apple[-1] == candidate[-1]
        expected = sample.target + " "
        reference = apple[-1] == expected
        actual = candidate[-1] == expected
        self.apple_exact += reference
        self.candidate_exact += actual
        self.wins += actual and not reference
        self.losses += reference and not actual
        if sample.group == "clean":
            literal = tuple(sample.keys[: i + 1] for i, c in enumerate(sample.keys) if c == " ")
            self.apple_untouched += apple == (*literal, expected)
            self.candidate_untouched += candidate == (*literal, expected)
        self.apple_revisions += len(revisions(apple))
        self.candidate_revisions += len(revisions(candidate))
        self.matching_revisions += sum(
            apple[i] == candidate[i] for i in revisions(apple) & revisions(candidate)
        )


def report(apple: dict[str, Trace], candidate: dict[str, Trace], samples: list[Sample]) -> None:
    scores = {"all": Score()}
    for sample in samples:
        a, b = apple[sample.keys], candidate[sample.keys]
        for score in (scores["all"], scores.setdefault(sample.group, Score())):
            score.add(sample, a, b)
        if a != b or b[-1] != sample.target + " ":
            print(f"{sample.keys!r} -> {sample.target!r}  Apple {a}  candidate {b}")
    print("group       steps   traces   finals    exact Apple / candidate   wins / losses")
    for group, s in scores.items():
        print(
            f"{group:9} {s.matching_steps:3}/{s.steps:<4} {s.matching_traces:2}/{s.phrases:<4} "
            f"{s.matching_finals:2}/{s.phrases:<4}      {s.apple_exact:2} / {s.candidate_exact:2}"
            f" of {s.phrases:<4}          {s.wins:2} / {s.losses:2}"
        )
    total = scores["all"]
    if clean := scores.get("clean"):
        print(
            f"Clean at every Space: Apple {clean.apple_untouched}/{clean.phrases}, "
            f"candidate {clean.candidate_untouched}/{clean.phrases}"
        )
    print(
        f"Prior text revised on {total.apple_revisions} Apple and "
        f"{total.candidate_revisions} candidate commits, {total.matching_revisions} identical"
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("split", choices=["dev", "test"])
    parser.add_argument("apple_log", type=Path)
    parser.add_argument("candidate_log", type=Path)
    parser.add_argument("--candidate", choices=["Blurt", "Engine"], default="Blurt")
    args = parser.parse_args()
    cases = corpus(args.split)
    with args.apple_log.open() as left, args.candidate_log.open() as right:
        report(
            read_traces(left, args.split, "Apple", cases),
            read_traces(right, args.split, args.candidate, cases),
            cases,
        )
        if args.candidate == "Blurt":
            left.seek(0)
            right.seek(0)
            if not latency(
                read_traces(left, args.split, "Apple", cases, timing=True),
                read_traces(right, args.split, "Blurt", cases, timing=True),
            ):
                raise SystemExit("Latency gate failed: Blurt exceeded Apple at p50 or p95")
