import json
import urllib.request
from pathlib import Path
from unittest.mock import patch

import pytest

import public_benchmarks as bench


def sentence(fold: str) -> int:
    return next(n for n in range(1000) if bench.fold(n) == fold)


def lines(rows: list[dict]) -> str:
    return "".join(json.dumps(row) + "\n" for row in rows)


def typed(text: str, gold: list[str], sentence_id: int, **more) -> dict:
    row = {
        "typed_text": text,
        "typed_words": text.split(),
        "gold_words": gold,
        "sentence_id": sentence_id,
    }
    return row | {"gold_alts": [[] for _ in gold], "count": 2, "status": "unchanged"} | more


def item(name: str, number: int, context: str, truth: str, typed: str = "", kind: str = "") -> dict:
    return {
        "id": f"{name}:{number}",
        "context": context,
        "truth": truth,
        "typed": typed,
        "kind": kind,
    }


@pytest.fixture
def hub(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    """A working folder, and a Hub that serves these files in place of the real sets."""
    held, train = sentence("test"), sentence("train")
    files = {
        "data/typing37k_clean.jsonl": [
            typed("teh cat sat", ["the", "cat", "sat"], held),
            typed("a dog ran of", ["a", "dog", "ran", "off"], held, gold_alts=[[], [], [], ["of"]]),
            typed("we go", ["we", "go"], held),
            typed("never replayed", ["never", "replayed"], held),
            typed("gone away", ["gone", "away"], held, status="removed"),
            typed("in training", ["in", "training"], train),
        ],
    }
    for name in bench.FIX:
        files[f"data/{name}-seed1.jsonl"] = [
            item(name, 1, "it was teh ", "the", "teh", "wrong"),
            item(name, 2, "it was fine ", "fine", "fine"),
            item(name, 3, "a|b ", "b", "b"),
        ]
        answers = [{"id": f"{name}:1", "output": "the"}, {"id": f"{name}:2", "output": "fine"}]
        files |= {f"predictions/{system}-{name}-seed1.jsonl": answers for system in bench.PUBLISHED}
    for name in bench.COMPLETE:
        files[f"data/{name}-seed1.jsonl"] = [
            item(name, 1, "see you tom", "orrow then"),
            item(name, 2, "see you ", "later"),
            item(name, 3, "never replayed", "x"),
        ]
        shown: list[dict] = [
            {"id": f"{name}:1", "output": "orrow"},
            {"id": f"{name}:2", "output": None},
        ]
        files |= {f"predictions/{system}-{name}-seed1.jsonl": shown for system in bench.PUBLISHED}

    def serve(url: str, dest: Path) -> None:
        path = url.split("/resolve/")[1].split("/", 1)[1]
        dest.write_text(lines(files.get(path, [])))

    monkeypatch.setattr(bench, "WORK", tmp_path)
    monkeypatch.setattr(urllib.request, "urlretrieve", serve)
    return tmp_path


def test_make_writes_one_split_per_benchmark(
    hub: Path, capsys: pytest.CaptureFixture[str], monkeypatch: pytest.MonkeyPatch
):
    bench.main(["make"])
    splits = json.loads((hub / "public.json").read_text())
    assert [case["keys"] for case in splits["t37k"]] == [
        "a dog ran of",
        "never replayed",
        "teh cat sat",
        "we go",
    ]
    # The closing Space is the replay's to type, and a line with a field separator can't be replayed.
    assert [case["keys"] for case in splits["msfix"]] == ["it was fine", "it was teh"]
    assert [case["keys"] for case in splits["mscomplete"]] == [
        "never replayed",
        "see you ",
        "see you tom",
    ]
    assert capsys.readouterr().out.split() == ["t37k", "4", "msfix", "2", "mscomplete", "3"]
    # A second run reads the files it already fetched.
    monkeypatch.undo()
    monkeypatch.setattr(bench, "WORK", hub)
    monkeypatch.setattr(urllib.request, "urlretrieve", None)
    bench.main(["make"])


@pytest.mark.parametrize("failure", [ConnectionResetError, KeyboardInterrupt])
def test_make_retries_an_interrupted_dataset_download(hub, monkeypatch, failure):
    # A download can end after a whole JSONL record. That prefix parses as a
    # smaller dataset, so a later run must not treat it as a cache hit.
    def interrupted(url: str, dest: Path) -> None:
        dest.write_text(lines([typed("teh cat sat", ["the", "cat", "sat"], sentence("test"))]))
        raise failure()

    with monkeypatch.context() as patch:
        patch.setattr(urllib.request, "urlretrieve", interrupted)
        with pytest.raises(failure):
            bench.main(["make"])

    # The fixture serves all records on the next attempt, without a real request.
    bench.main(["make"])
    splits = json.loads((hub / "public.json").read_text())
    assert len(splits["t37k"]) == 4
    assert {case["keys"] for case in splits["t37k"]} == {
        "a dog ran of",
        "never replayed",
        "teh cat sat",
        "we go",
    }
    assert not list((hub / "public").rglob(".download-*"))


def test_score_reads_the_replay_logs(hub: Path, capsys: pytest.CaptureFixture[str]):
    (hub / "run.t37k.log").write_text(
        "noise\n"
        "PHRASE|t37k|Engine|teh cat sat|teh |the cat |the cat sat |\n"
        "PHRASE|t37k|Engine|a dog ran of|a |a dog |a dog ran |a dog ran off |\n"
        "\u200bPHRASE|t37k|Engine|we go|we |wego |\n"
    )
    (hub / "run.msfix.log").write_text(
        "PHRASE|msfix|Engine|it was teh|it |it was |it was the |\nPHRASE|msfix|Engine|it was fine|it |it was |it was find |\n"
    )
    (hub / "run.mscomplete.log").write_text(
        "CHOICES|mscomplete|see you tom|tom\ttomorrow\ttomato|\nCHOICES|mscomplete|see you ||\n"
    )
    bench.main(["score", "run"])
    out = " ".join(capsys.readouterr().out.split())
    # One typo of two fixed ("of" is also accepted where it was typed), counted twice each.
    assert "typos fixed 2/2 = 100.00%" in out
    # Two words joined into one leave both of their places wrong.
    assert "correct words changed 4/16 = 25.000%" in out
    assert "Blurt -380.0 keys/100 words repaired 100.0% spoiled 10000.0/10k" in out
    assert "macOS built-in +12.0 keys/100 words repaired 100.0% spoiled 0.0/10k" in out
    assert "Blurt +2.000 keys/prompt shown 50.0% right 100.0%" in out
    assert "makes-sense 36 KB +2.000 keys/prompt shown 50.0% right 100.0%" in out


def test_retype_counts_backspaces_and_new_keys():
    assert bench.retype("the", "the") == 0
    # Back over the Space and "eh", then "he" and the Space again.
    assert bench.retype("teh", "the") == 6
    assert bench.retype("th", "the") == 3


def test_slots_keep_each_typed_word_in_its_place():
    assert bench.slots(["a", "b"], ["a", "c"]) == ["a", "c"]
    assert bench.slots(["a", "lot", "of"], ["alot", "of"]) == ["", "", "of"]
    assert bench.slots(["x", "y", "end"], ["p", "q", "end", "more"]) == ["p", "q", "end"]


def test_suggestion_is_what_the_bar_would_add():
    assert bench.suggestion("see you tom", ["tom", "Tomorrow"]) == "orrow"
    assert bench.suggestion("see you ", ["later"]) == "later"
    assert bench.suggestion("see you tom", ["later"]) is None


def test_a_wrong_suggestion_costs_keystrokes():
    found = [item("c", 1, "a", "bc"), item("c", 2, "a", "xy")]
    assert bench.complete_score(found, {"c:1": "bc", "c:2": "no"}) == (-0.5, 100.0, 50.0)
    assert bench.complete_score(found, {"c:1": None, "c:2": None}) == (0.0, 0.0, 0.0)


def test_score_skips_a_split_with_no_log(hub: Path, capsys: pytest.CaptureFixture[str]):
    bench.main(["score", "absent"])
    out = capsys.readouterr().out
    assert "t37k: no absent.t37k.log" in out
    assert "keys" not in out


@pytest.mark.parametrize(
    ("typed_text", "gold", "output", "expected"),
    [
        ("we", ["we"], "we ", "typos fixed 0/0 = n/a"),
        ("teh", ["the"], "the ", "correct words changed 0/0 = n/a"),
    ],
)
def test_t37k_reports_missing_cohorts_without_dividing_by_zero(
    hub, monkeypatch, capsys, typed_text, gold, output, expected
):
    monkeypatch.setattr(bench, "held_out", lambda: [typed(typed_text, gold, sentence("test"))])
    (hub / "partial.t37k.log").write_text(f"PHRASE|t37k|Engine|{typed_text}|{output}|\n")
    bench.score_t37k("partial")
    assert expected in capsys.readouterr().out


@pytest.mark.parametrize("keys", ["it was teh", "it was fine"])
def test_partial_fix_run_does_not_abort_completion_scores(hub, capsys, keys):
    (hub / "partial.msfix.log").write_text(f"PHRASE|msfix|Engine|{keys}|it |it was |{keys} |\n")
    (hub / "partial.mscomplete.log").write_text("CHOICES|mscomplete|see you tom|tomorrow|\n")

    bench.score_makes_sense("partial")

    out = capsys.readouterr().out
    assert "fix-oasst2" in out and "needs both typo and clean cases" in out
    assert "complete-oasst2" in out and "keys/prompt" in out


@pytest.mark.parametrize(
    ("split", "valid", "truncated", "expected"),
    [
        (
            "t37k",
            "PHRASE|t37k|Engine|we go|we |we go |\n",
            "PHRASE|t37k|Engine|teh cat sat|teh |the cat |the cat s",
            ({"we go": "we go "}, {}),
        ),
        (
            "t37k",
            "PHRASE|t37k|Engine|we go|we |we go |\n",
            "PHRASE|t37k|Engine|teh cat sat|teh |the cat |",
            ({"we go": "we go "}, {}),
        ),
        (
            "mscomplete",
            "CHOICES|mscomplete|see you ||\n",
            "CHOICES|mscomplete|see you tom|tomorrow\ttomato",
            ({}, {"see you ": []}),
        ),
    ],
)
def test_partial_replay_ignores_truncated_record(hub, capsys, split, valid, truncated, expected):
    (hub / f"partial.{split}.log").write_text(valid + truncated)
    assert bench.replay("partial", split) == expected
    assert "incomplete" in capsys.readouterr().out.lower()


def test_partial_replay_preserves_complete_last_record_without_newline(hub):
    (hub / "last.mscomplete.log").write_text(
        "CHOICES|mscomplete|see you tom|tomorrow|\r\nCHOICES|mscomplete|see you ||"
    )
    assert bench.replay("last", "mscomplete") == ({}, {"see you tom": ["tomorrow"], "see you ": []})


def test_wilson_ci_and_edit_distance():
    assert bench.wilson_ci(0, 0) == (0.0, 0.0)
    lo, hi = bench.wilson_ci(70, 100)
    assert 60.0 < lo < 70.0 < hi < 80.0
    assert bench.edit_distance("teh", "the") == 1
    assert bench.edit_distance("tommorow", "tomorrow") == 2
    assert bench.edit_distance("abc", "xyz") == 3


def test_score_detail_prints_cis_and_stratified_slices(
    hub: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
):
    held = sentence("test")
    extra_rows = [
        typed(
            "teh Bob dont tommorow abcdxyz", ["the", "Bob", "don't", "tomorrow", "testing"], held
        ),
        typed("unseen line", ["unseen", "line"], held),
        typed("we Cap don't", ["we", "Cap", "don't"], held),
    ]
    (hub / "public/typing37k-clean/data/typing37k_clean.jsonl").parent.mkdir(
        parents=True, exist_ok=True
    )
    (hub / "public/typing37k-clean/data/typing37k_clean.jsonl").write_text(lines(extra_rows))
    (hub / "det.t37k.log").write_text(
        "PHRASE|t37k|Engine|teh Bob dont tommorow abcdxyz|the |the Bob |the Bob don't |the Bob don't tomorrow |the Bob don't tomorrow abcdxyz |\n"
        "PHRASE|t37k|Engine|we Cap don't|we |we Cap |we Cap don't |\n"
    )
    assert bench.t37k_slices("absent") == {}
    bench.main(["score", "det", "--detail"])
    out = capsys.readouterr().out
    assert "95% CI:" in out
    assert "[edit=1 ]" in out
    assert "[edit=2 ]" in out
    assert "[edit>=3]" in out
    assert "[mid_cap]" in out
    assert "[apos   ]" in out


def test_detail_uses_one_replay_and_corpus_pass(hub, capsys):
    (hub / "partial.t37k.log").write_text(
        "PHRASE|t37k|Engine|teh cat sat|the |the cat |the cat sat |\n"
        "PHRASE|t37k|Engine|we go|we |\n"
    )
    with patch.object(bench, "rows", wraps=bench.rows) as rows:
        bench.score_t37k("partial", detail=True)
    out = capsys.readouterr().out
    assert out.count("skipped 1 incomplete replay record(s)") == 1
    rows.assert_called_once()
    assert "typos fixed 2/2 = 100.00%" in out
    assert "correct words changed 0/4 = 0.000%" in out
    assert "[edit=1 ]  typos 100.00% (2/2)" in out


def test_detail_with_no_matching_rows_keeps_the_empty_summary(hub, capsys):
    (hub / "other.t37k.log").write_text("PHRASE|t37k|Engine|other|other |\n")
    bench.score_t37k("other", detail=True)
    assert capsys.readouterr().out.splitlines() == [
        "t37k  typos fixed 0/0 = n/a",
        "t37k  correct words changed 0/0 = n/a",
    ]
