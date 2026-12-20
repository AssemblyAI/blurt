"""Offline checks on the language resource. No network or training files in CI."""

from itertools import repeat
from pathlib import Path

import pytest

import english_usage as usage


def sentence(text: str) -> dict[str, object]:
    return {"PersonX": "Jules", "PersonY": "", "PersonZ": "", "narrative": text, "dialogue": []}


def test_tokens() -> None:
    row = sentence("Jules likes it. I’m happy.")
    row["dialogue"] = ["It's sunny."] * 5 + ["Omitted."]
    assert (
        list(usage.tokens(row)) == [["@", "likes", "it", "I'm", "happy"]] + [["It's", "sunny"]] * 5
    )


def test_compile_usage() -> None:
    data = list(usage.compile_usage(repeat(sentence("Jules likes the sun."), 10001)))
    assert data[0] == usage.CREDIT
    assert "0\t1" in data
    assert "1 2\t3" in data
    assert "sun 53" in data
    assert not any("jules" in line for line in data)


def test_casing_and_contractions_come_from_the_corpus() -> None:
    lines = list(usage.compile_usage(repeat(sentence("X Xylia's name is X."), 100)))
    assert "X 31" in lines
    assert "Xylia's 27" in lines


def test_training_only(tmp_path: Path) -> None:
    other = tmp_path / "test.parquet"
    other.write_bytes(b"not the training file")
    with pytest.raises(ValueError, match="train.parquet"):
        next(usage.training(other))


def test_resource() -> None:
    keyboard = Path(__file__).resolve().parents[2] / "App/BlurtiOS/BlurtKeyboard"
    resource = (keyboard / "EnglishUsage.txt").read_text().splitlines()
    assert resource[0] == usage.CREDIT
    frequencies: set[str] = set()
    for line in resource[1:]:
        if "\t" in line:
            context, ranked = line.split("\t")
            assert len(context.split()) in (1, 2)
            assert len(set(ranked.split())) == len(ranked.split()) <= 30
            assert all(0 < int(n) <= len(frequencies) for n in ranked.split())
            assert all(0 <= int(n) <= len(frequencies) for n in context.split())
        else:
            word, weight = line.split()
            assert word != "@" and word not in frequencies
            assert 0 < int(weight) < 100
            frequencies.add(word)
