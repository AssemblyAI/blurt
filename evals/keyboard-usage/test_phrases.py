import re

import pytest

from phrases import Sample, Score, corpus, latency, read_traces, report, revisions


def test_splits():
    seen_keys: set[str] = set()
    seen_targets: set[str] = set()
    for split in ("dev", "test"):
        cases = corpus(split)
        assert {case.group for case in cases} == {
            "typos",
            "boundary",
            "joined",
            "context",
            "lookback",
            "clean",
        }
        for case in cases:
            assert re.fullmatch("[a-z]+( [a-z]+)+", case.keys)
            assert case.keys not in seen_keys and case.target not in seen_targets
            assert (case.keys == case.target) == (case.group == "clean")
            seen_keys.add(case.keys)
        seen_targets.update(case.target for case in cases)


def test_complete_runs_only():
    samples = [Sample("context", "how ate you", "how are you")]
    row = "PHRASE|dev|Apple|how ate you|how |how ate |how are you |\n"

    def parse(*lines: str):
        return read_traces(lines, "dev", "Apple", samples)

    parsed = parse("xcodebuild output", row, row.replace("Apple", "Blurt"))
    assert parsed["how ate you"] == ("how ", "how ate ", "how are you ")
    assert parse("\u200b" * 4 + row) == parsed
    with pytest.raises(ValueError, match="Duplicate"):
        parse(row, row)
    with pytest.raises(ValueError, match="Incomplete"):
        parse(row.replace("you |", "you|"))
    with pytest.raises(ValueError, match="Incomplete"):
        parse(row.replace("how ate |", ""))
    with pytest.raises(ValueError, match="differ"):
        parse(row.replace("dev", "test"))


def test_timing_vs_accuracy(capsys):
    samples = [
        Sample("typos", "se e", "see"),
        Sample("context", "how ate you", "how are you"),
        Sample("clean", "its tail", "its tail"),
    ]
    a = {
        "se e": ("se ", "se e "),
        "how ate you": ("how ", "how ate ", "how are you "),
        "its tail": ("its ", "its tail "),
    }
    b = {
        "se e": ("se ", "see "),
        "how ate you": ("how ", "how are ", "how are you "),
        "its tail": ("it’s ", "it’s tail "),
    }
    assert revisions(a["how ate you"]) == {2}
    score = Score()
    for sample in samples:
        score.add(sample, a[sample.keys], b[sample.keys])
    assert (score.steps, score.matching_steps, score.matching_finals, score.matching_traces) == (
        7,
        3,
        1,
        0,
    )
    assert (score.apple_exact, score.candidate_exact, score.wins, score.losses) == (2, 2, 1, 1)
    assert (score.apple_revisions, score.candidate_revisions, score.matching_revisions) == (1, 1, 0)
    report(a, b, samples)
    output = capsys.readouterr().out
    assert "0 identical" in output
    assert "Clean at every Space: Apple 1/1, candidate 0/1" in output
    report(a, a, samples)
    assert "1 identical" in capsys.readouterr().out


def test_restoring_a_clean_phrase_is_distinct_from_leaving_it_alone():
    score = Score()
    case = Sample("clean", "its tail", "its tail")
    score.add(case, ("it’s ", "its tail "), ("its ", "its tail "))
    assert score.apple_exact == score.candidate_exact == 1
    assert (score.apple_untouched, score.candidate_untouched) == (0, 1)


def test_latency_requires_both_percentiles():
    sample = Sample("clean", "we are here", "we are here")
    row = "SPACE_NS|test|Apple|we are here|120000000|110000000|90000000|"
    apple = read_traces([row], "test", "Apple", [sample], timing=True)
    assert latency(apple, apple)
    assert not latency(apple, {sample.keys: ("80000000", "110000001", "119000000")})
    assert not latency(apple, {sample.keys: ("80000000", "90000000", "120000001")})
    with pytest.raises(ValueError, match="Incomplete"):
        read_traces([row.replace("90000000", "0")], "test", "Apple", [sample], timing=True)
