"""No downloads or service keys. Small pools make leakage visible."""

from __future__ import annotations

import hashlib
import io
import json

import pytest

import corpus
import dictation_mix as mix
import optimize_cleanup_prompt as cli


def test_pinned_data_checked_on_download_and_on_disk(monkeypatch, tmp_path):
    name = "train-3337.jsonl"
    contents = b"one public training row"
    monkeypatch.setenv("XDG_CACHE_HOME", str(tmp_path))
    monkeypatch.setitem(mix.FILES, name, hashlib.sha256(contents).hexdigest())
    urls = []

    def download(url, timeout):
        urls.append(url)
        return io.BytesIO(contents)

    monkeypatch.setattr("urllib.request.urlopen", download)
    assert mix._read(name) == mix._read(name) == contents.decode()
    assert urls == [f"{mix.ROOT}/{name}"]
    next(tmp_path.rglob(name)).write_text("modified")
    with pytest.raises(ValueError, match="Unexpected content"):
        mix._read(name)
    with pytest.raises(ValueError, match="Unexpected content"):
        mix._read("benchmark-123.jsonl")
    assert not list(tmp_path.rglob("benchmark-123.jsonl"))


@pytest.fixture
def pools(monkeypatch):
    def sample(name):
        field = "output" if name.startswith("train") else "expected"
        rows = {
            "train-3337.jsonl": [
                ("Ship to room 8, no 18.", "Ship to room 18."),
                ("Take this out", "Already a test target."),
                ("Don't change this.", "Don't change this."),
                ("Remove everything", ""),
                ("", "No source text here."),
                ("Missing the rest", "Too short"),
                ("Other incoming draft.", "AN OUTSIDE draft!"),
                ("A held out phrase", "This cannot reach search."),
            ],
            "heldout-374.jsonl": [
                ("A short memo", "A short memo"),
                ("Keep my lines", "First point.\nSecond point."),
                ("Already a test target?", "Duplicate across splits."),
            ],
            "benchmark-123.jsonl": [
                ("Original test input.", "Already a test target."),
                ("Second uh input.", "Second clean input."),
                ("A held out phrase", ""),
            ],
        }[name]
        pairs = [{"input": i, field: t, "category": "retraction"} for i, t in rows]
        for category in ("speaker_grammar", "wrong_word_right_transcription", "format_intent"):
            pairs.append(
                {
                    "input": f"Exclude {category} from {name}",
                    field: f"Skip this {category} in {name}",
                    "category": category,
                }
            )
        return "\n".join(map(json.dumps, pairs))

    def nyra(*, source, limit):
        assert source == "nyra"
        rows = (
            corpus.Utterance("My own clean phrase.", "Um my own clean phrase.", source=source),
            corpus.Utterance("not in our training", "ORIGINAL test input", source=source),
        )
        return corpus.Corpus(rows[:limit], source, {})

    monkeypatch.setattr(mix, "_read", sample)
    monkeypatch.setattr(corpus, "load", nyra)


def test_fixed_pools_keep_structure_and_exclude_both_sides(pools, tmp_path, capsys):
    reserve = tmp_path / "checks.jsonl"
    reserve.write_text(
        json.dumps({"disfluent": "An outside draft", "reference": "Different target"})
    )
    argv = ["--source", "dictation", "--reserve-jsonl", str(reserve), "--gepa-valset", "1"]
    args = cli.parse_args(argv)
    loaded, train, dev, test = cli.load_splits(args)
    assert cli.load_splits(args) == (loaded, train, dev, test)
    assert len(loaded) == 7
    assert loaded.detail["training_targets_with_digits"] == loaded.detail["training_unchanged"] == 1
    assert {u.reference for u in train} == {
        "My own clean phrase.",
        "Ship to room 18.",
        "Don't change this.",
    }
    assert {u.reference for u in dev} == {"A short memo", "First point.\nSecond point."}
    assert {u.reference for u in test} == {"Already a test target.", "Second clean input."}
    assert cli.main([*argv, "--dry-run"]) == 0
    assert "2 train / 1 optimizer valset / 2 dev / 2 test" in capsys.readouterr().out


def test_caps_never_move_evaluation_pairs_to_search(pools):
    _, train, dev, test = mix.load(limit=10, seed=5, dev_size=0.5, test_size=1, reserve_jsonl=None)
    assert len(dev) == len(test) == 1
    assert len(train) == 4
    assert not any("test" in u.reference for u in train)
    with pytest.raises(ValueError, match="nonempty"):
        mix.load(limit=10, seed=5, dev_size=0.01, test_size=1, reserve_jsonl=None)


def test_empty_training_fails_before_model_calls(pools):
    with pytest.raises(SystemExit, match="No training pairs"):
        cli.main(["--source", "dictation", "--gepa-valset", "500"])


@pytest.mark.parametrize(
    "args",
    [
        ["--source", "dictation", "--jsonl", "rows.jsonl"],
        ["--source", "dictation", "--split", "test"],
        ["--source", "dictation", "--voicearena-in-search"],
        ["--source", "dictation", "--dev-fraction", "0"],
        ["--source", "nyra", "--reserve-jsonl", "test.jsonl"],
    ],
)
def test_incompatible_options_fail_before_download(args):
    with pytest.raises(SystemExit):
        cli.parse_args(args)
