"""Offline tests for `optimize_roman_rule.py`: corpus, splits, grading, gating, proposals."""

from __future__ import annotations

import json
from pathlib import Path

import pytest

import live
import optimize_roman_rule as orr
import roman_script as rs

HINDI = "मैं अभी meeting में हूँ"
ROMAN = "Main abhi meeting mein hoon"


def _item(**overrides) -> dict:
    item = {"key": "codemixed/hi/x", "source": "codemixed", "language": "hi"}
    return item | {"reference": HINDI, "verbatim": HINDI} | overrides


@pytest.fixture
def cache(monkeypatch, tmp_path):
    monkeypatch.setenv("XDG_CACHE_HOME", str(tmp_path))
    return tmp_path / "blurt-evals" / "roman-rule"


def test_compose_swaps_only_the_rule():
    for mode in orr.MODELS:
        shipped = rs.instruction(mode, "roman")
        assert orr.compose(mode, rs.ROMAN_SCRIPT_RULE) == shipped
        assert orr.compose(mode, "NEW") == shipped.removesuffix(rs.ROMAN_SCRIPT_RULE) + "NEW"


def test_write_codemixed_keeps_count_per_language(monkeypatch):
    prompts = []

    def chat(model, system, user, api_key, max_tokens):
        prompts.append(user)
        return 'Sure:\n["one", "two", "three"]' if "Greek" not in user else "no list"

    monkeypatch.setattr(rs, "chat", chat)
    sentences = orr.write_codemixed("key", 2)
    assert len(prompts) == len(orr.VOICES)
    assert sentences[:2] == [{"language": "hi", "text": "one"}, {"language": "hi", "text": "two"}]
    assert {s["language"] for s in sentences} == set(orr.VOICES) - {"el"}


def test_build_corpus_transcribes_once_and_caches(monkeypatch, cache, tmp_path):
    fixture = tmp_path / "mixed.json"
    mixed = [{"language": "hi", "text": t} for t in (HINDI, "दूसरा", "तीसरा")]
    fixture.write_text(json.dumps(mixed), "utf-8")
    monkeypatch.setattr(orr, "CODEMIXED", fixture)
    monkeypatch.setattr(orr, "FLEURS_LANGUAGES", ("hi_in",))
    rows = [{"id": 1, "raw_transcription": "नमस्ते", "audio": "/a/1.wav"}]
    monkeypatch.setattr(rs, "clips", lambda language, count: rows)
    monkeypatch.setattr(live, "recorded", lambda url, directory: b"rec:" + url.encode())
    monkeypatch.setattr(live, "synthesize", lambda text, d, voice: f"say:{voice}:{text}".encode())
    calls = []

    def transcribe(pcm, api_key, instruction):
        calls.append(pcm)
        return {"text": "" if b"\xe0\xa4\xa6" in pcm else pcm.decode()}  # "दूसरा" heard as silence

    monkeypatch.setattr(live, "transcribe", transcribe)
    items = orr.build_corpus("key", per_language=2, jobs=1)
    assert [i["verbatim"] for i in items] == ["rec:/a/1.wav", f"say:Lekha:{HINDI}"]
    assert items[0]["audio"] == "/a/1.wav" and items[1]["source"] == "codemixed"
    assert len(calls) == 3  # the third sentence is over per_language
    assert orr.build_corpus("key", per_language=2, jobs=1) == items and len(calls) == 3
    assert (cache / "corpus.json").exists()


def test_build_corpus_without_the_fixture(monkeypatch, cache, tmp_path):
    monkeypatch.setattr(orr, "CODEMIXED", tmp_path / "missing.json")
    monkeypatch.setattr(orr, "FLEURS_LANGUAGES", ())
    assert orr.build_corpus("key", per_language=1) == []


def test_split_runs_every_clip_in_both_modes_in_order(monkeypatch):
    monkeypatch.setattr(orr, "SPLITS", {"train": 2, "val": 1, "test": 1})
    items = [_item(key=str(i)) for i in range(5)] + [_item(key="g", language="ru")]
    splits = orr.split(items)
    assert [(i["item"]["key"], i["mode"]) for i in splits["train"]] == [
        ("0", "smart"),
        ("0", "fast"),
        ("1", "smart"),
        ("1", "fast"),
        ("g", "smart"),
        ("g", "fast"),
    ]
    assert [i["item"]["key"] for i in splits["val"]] == ["2", "2"]
    assert [i["item"]["key"] for i in splits["test"]] == ["3", "3"]  # "4" is left over


def test_judge_caches_verdicts_but_not_failures(monkeypatch, tmp_path):
    answers = iter([{"verdict": None, "reason": "down"}, {"verdict": "changed", "reason": "r"}])
    asked = []

    def judge(verbatim, output, model, api_key, reference):
        asked.append(output)
        return next(answers)

    monkeypatch.setattr(rs, "judge", judge)
    path = tmp_path / "j.json"
    cached = orr.Judge("m", "key", path)
    assert cached("v", "o", "r")["verdict"] is None
    assert cached("v", "o", "r")["verdict"] == "changed"
    assert cached("v", "o", "r")["verdict"] == "changed" and len(asked) == 2
    cached.save()
    assert orr.Judge("m", "key", path)("v", "o", "r")["verdict"] == "changed"
    assert orr.Judge("m", "key").path.name == "judge-m.json"


SENT = orr.compose("fast", rs.ROMAN_SCRIPT_RULE)
PASS = {"verdict": "transliteration", "reason": "ok"}


def test_a_clean_romanization_earns_full_credit():
    assert orr.grade(_item(), ROMAN, SENT, PASS) == (1.0, [])


def test_grade_charges_each_failure():
    score, issues = orr.grade(_item(), HINDI, SENT, None)
    assert score == pytest.approx(0.5 * rs.score(HINDI, "")["latin"]) and "Latin" in issues[0]
    score, issues = orr.grade(_item(), ROMAN, SENT, {"verdict": "changed", "reason": "dropped"})
    assert score == pytest.approx(0.6) and issues == ["Judged changed: dropped"]
    assert orr.grade(_item(), ROMAN, SENT, None)[0] == pytest.approx(orr.UNJUDGED_CREDIT)
    score, issues = orr.grade(_item(), "Main abhī meeting mein hoon", SENT, PASS)
    assert score == pytest.approx(0.85) and "diacritic" in issues[0]
    score, issues = orr.grade(_item(), "Main abhi mīting mein hoon", SENT, PASS)
    assert "meeting" in issues[-1] and score < 0.85
    score, issues = orr.grade(_item(), "Main", SENT, PASS)
    assert any("word count" in issue for issue in issues)
    english = "The meeting of the team was moved from this room and they were late for it"
    score, issues = orr.grade(_item(verbatim=" ".join([HINDI] * 4)), english, SENT, PASS)
    assert any("translation" in issue for issue in issues)


def test_grade_zeroes_a_discarded_rewrite_and_spares_english_stt_lost():
    assert orr.grade(_item(), "", SENT, None)[0] == 0.0
    heard_native = _item(verbatim="मैं अभी मीटिंग में हूँ")
    assert orr.grade(heard_native, "Main abhi miting mein hoon", SENT, PASS) == (1.0, [])


def test_rollout_romanizes_judges_and_survives_a_failed_call(monkeypatch):
    sent = []

    def chat(model, system, user, api_key):
        sent.append(model)
        if model == orr.MODELS["smart"]:
            raise OSError("gateway down")
        return ROMAN

    monkeypatch.setattr(rs, "chat", chat)
    judged = []

    def judge(verbatim, output, reference):
        judged.append(output)
        return PASS

    fast, smart = orr.evaluate(
        "RULE", [{"item": _item(), "mode": m} for m in ("fast", "smart")], "key", judge, jobs=1
    )
    assert fast["score"] == 1.0 and judged == [ROMAN]
    assert smart["score"] == 0.0 and "gateway down" in smart["issues"][0]
    slices = {"all": 0.5, "codemixed": 0.5, "fast": 1.0, "hi": 0.5, "smart": 0.0}
    assert orr.breakdown([fast, smart]) == slices


@pytest.mark.parametrize(
    ("rule", "problem"),
    [
        ("", "empty"),
        ("x" * (orr.MAX_RULE + 1), "characters"),
        ("One.\nTwo, English, translate.", "paragraph"),
        ("Romanize – keep English, do not translate.", "ASCII"),
        ('Write "kal" in English, do not translate.', "quotation"),
        ("Romanize words, e.g. greetings; keep English; do not translate.", "examples"),
        ("Romanize everything.", "translate"),
        (rs.ROMAN_SCRIPT_RULE, None),
    ],
)
def test_gate(rule, problem):
    verdict = orr.gate(rule)
    assert verdict is None if problem is None else problem in (verdict or "")


def test_propose_reasks_until_a_proposal_passes_the_gate(monkeypatch):
    replies = iter(
        [
            OSError("busy"),
            "Thinking...\n```\nUse e.g. examples.\n```",
            "```text\nRomanize   every word;\nkeep English, never translate.\n```",
        ]
    )
    prompts = []

    def chat(model, system, user, api_key, max_tokens):
        prompts.append(user)
        reply = next(replies)
        if isinstance(reply, Exception):
            raise reply
        return reply

    monkeypatch.setattr(rs, "chat", chat)
    result = {"item": _item(), "mode": "fast", "rewrite": HINDI, "score": 0.1, "issues": ["bad"]}
    assert (
        orr.propose("OLD", [result], "key") == "Romanize every word; keep English, never translate."
    )
    assert "OLD" in prompts[0] and "Feedback: bad" in prompts[0] and HINDI in prompts[0]
    assert "rejected because it gives examples" in prompts[2]


def test_propose_keeps_the_rule_when_every_attempt_fails(monkeypatch):
    monkeypatch.setattr(rs, "chat", lambda *args, **kwargs: "no block")
    passing = {"item": _item(), "mode": "smart", "rewrite": ROMAN, "score": 1.0, "issues": []}
    assert orr.propose("OLD", [passing], "key", attempts=2) == "OLD"


def test_confirm_grades_the_live_route(monkeypatch):
    monkeypatch.setattr(live, "recorded", lambda url, directory: b"pcm")
    monkeypatch.setattr(live, "synthesize", lambda text, directory, voice: b"say")
    sent = []

    def transcribe(pcm, api_key, instruction, rewrite_mode):
        sent.append((pcm, rewrite_mode, instruction.endswith("RULE")))
        if pcm == b"say":
            raise live.Unavailable("413")
        return {"text": HINDI, "llm_response": ROMAN}

    monkeypatch.setattr(live, "transcribe", transcribe)
    fleurs = _item(source="fleurs", audio="/a.wav", key="fleurs/hi_in/1")
    judge = lambda verbatim, output, reference: PASS  # noqa: E731
    instances = [{"item": fleurs, "mode": "fast"}, {"item": _item(), "mode": "smart"}]
    good, failed = orr.confirm("RULE", instances, "key", judge, jobs=1)
    assert good["score"] == 1.0 and failed["score"] == 0.0 and "413" in failed["issues"][0]
    assert sent == [(b"pcm", "fast", True), (b"say", "smart", True)]


def test_report_prints_passes_and_slices():
    results = [
        {"item": _item(), "mode": "fast", "score": 1.0},
        {"item": _item(), "mode": "smart", "score": 0.5},
    ]
    lines = orr.report("best", "RULE", results)
    assert lines[0] == "best: RULE" and lines[1].startswith("  full passes 1/2")
    assert "fast 1.000" in "".join(lines[2:])


def test_the_code_mixed_fixture_is_well_formed():
    sentences = json.loads(Path(orr.CODEMIXED).read_text("utf-8"))
    assert {s["language"] for s in sentences} == set(orr.VOICES)
    assert all(s["text"].strip() for s in sentences)
