"""Offline tests for `roman_script.py`: the instruction mirror, the scores, and a faked run."""

from __future__ import annotations

import io
import json
import re
import tarfile
import time
import urllib.error
import urllib.request
from pathlib import Path

import pytest

import candidates
import live
import roman_script as rs

HINDI = "नमस्ते दुनिया"


@pytest.fixture(autouse=True)
def _no_backoff(monkeypatch):
    """The gateway's retry backoff, made instant."""
    monkeypatch.setattr(time, "sleep", lambda seconds: None)


def _swift_string(name: str) -> str:
    """A `static let <name> = "…" + "…"` constant from CleanupInstruction.swift, unescaped."""
    swift = Path(__file__).resolve().parents[2] / "Sources/BlurtAssemblyAI/CleanupInstruction.swift"
    match = re.search(rf"static let {name} =(.*?)\n\n", swift.read_text(encoding="utf-8"), re.S)
    assert match, name
    return "".join(re.findall(r'"((?:[^"\\]|\\.)*)"', match.group(1))).replace("\\n", "\n")


def test_the_mirrored_constants_match_the_app_s_byte_for_byte():
    assert _swift_string("preservationRule") == rs.PRESERVATION_RULE
    assert _swift_string("styledPreservationRule") == rs.STYLED_PRESERVATION_RULE
    assert _swift_string("customStylePreamble") == rs.CUSTOM_STYLE_PREAMBLE
    assert _swift_string("romanScriptRule") == rs.ROMAN_SCRIPT_RULE


def test_native_sends_the_shipped_base_and_roman_styles_it_and_appends_the_rule():
    assert rs.instruction("smart", "native") == candidates.SMART_WINNER
    assert rs.instruction("fast", "native") == candidates.PRIOR_WINNER
    roman = rs.instruction("fast", "roman")
    assert roman.endswith(rs.CUSTOM_STYLE_PREAMBLE + rs.ROMAN_SCRIPT_RULE)
    assert rs.STYLED_PRESERVATION_RULE in roman and rs.PRESERVATION_RULE not in roman


def test_score_counts_script_diacritics_and_english_words():
    assert rs.score(HINDI, "")["latin"] == 0.0
    assert rs.score("namaste duniya", "") == {
        "letters": 13,
        "latin": 1.0,
        "marks": 0,
        "english": None,
        "native": None,
        "ratio": None,
        "function_words": 0.0,
    }
    assert rs.score("kyā hāl", "")["marks"] == 2
    assert rs.score("क़िला", "")["marks"] == 0  # a nukta is not a Latin diacritic
    assert rs.score("", "")["letters"] == 0
    assert rs.score("NASA ne kaha", "NASA ने कहा")["english"] == 1.0
    assert rs.score("naasa ne kaha", "NASA ने कहा")["english"] == 0.0
    assert rs.score(HINDI, "আমি")["native"] == 0.0  # Bengali speech written in Devanagari
    assert rs.score("আমি", "আমি তুমি")["native"] == 1.0
    assert rs.score("", "আমি")["native"] == 0.0
    assert rs.score("namaste duniya", "", HINDI)["ratio"] == 1.0
    assert rs.score("namaste", "", HINDI)["ratio"] == 0.5


#: Real Smart outputs from a FLEURS run (2026-12-07), and an English rendering of the first.
HINDI_ROMAN = (
    "Kuch anuon mein asthir kendrak hota hai, jiska matlab yeh hai ki unmein thode ya bina kisi "
    "jhatke se tutne ki pravriti hoti hai."
)
BENGALI_ROMAN = (
    "Ek jon shuddho matro aschorjo hote pare ei bhebe je jokhon notun kichu ashe tokhon keyboard "
    "kirokom hobe."
)
ENGLISH = (
    "Some atoms have an unstable nucleus, which means that they tend to break apart with little "
    "or no nudge."
)


def test_function_words_tell_a_translation_from_a_romanization():
    assert rs.score(HINDI_ROMAN, "")["function_words"] == 0.0
    assert rs.score(BENGALI_ROMAN, "")["function_words"] == 0.0
    assert rs.score(ENGLISH, "")["function_words"] >= rs.TRANSLATED_SHARE
    assert not rs.passes("roman", rs.score(ENGLISH, ""))


@pytest.mark.parametrize(
    ("script", "text", "reference", "expected"),
    [
        ("native", HINDI, "", True),
        ("native", "namaste", "", False),
        ("native", "", "", False),
        ("native", HINDI, "আমি", False),
        ("native", "আমি", "আমি", True),
        ("roman", "namaste duniya", "", True),
        ("roman", "namasté", "", False),
        ("roman", "NASA ne kaha", "NASA ने कहा", True),
        ("roman", "naasa ne kaha", "NASA ने कहा", False),
        ("roman", HINDI, "", False),
    ],
)
def test_passes(script, text, reference, expected):
    assert rs.passes(script, rs.score(text, reference)) is expected


@pytest.mark.parametrize("script", ["native", "roman"])
def test_an_output_far_off_the_verbatim_length_fails_either_script(script):
    verbatim = " ".join([HINDI] * 4)  # eight words
    text = HINDI if script == "native" else "namaste duniya"
    assert not rs.passes(script, rs.score(text, "", verbatim))  # half the sentence dropped
    assert rs.passes(script, rs.score(" ".join([text] * 4), "", verbatim))


def _gateway(monkeypatch, reply):
    """Answer the judge's gateway call with `reply`: a chat completion's content, or an error."""
    sent = []

    def urlopen(request, timeout):
        sent.append(json.loads(request.data))
        if isinstance(reply, Exception):
            raise reply
        return io.BytesIO(json.dumps({"choices": [{"message": {"content": reply}}]}).encode())

    monkeypatch.setattr(urllib.request, "urlopen", urlopen)
    return sent


def test_judge_takes_the_last_verdict_after_its_working(monkeypatch):
    _gateway(
        monkeypatch,
        'कुछ = Kuch {"verdict": "changed"} … all match.\n{"verdict": "transliteration", "reason": "ok"}',
    )
    assert rs.judge(HINDI, HINDI_ROMAN, "m", "key")["verdict"] == "transliteration"


def test_judge_reads_the_verdict_even_fenced(monkeypatch):
    sent = _gateway(monkeypatch, '```json\n{"verdict": "translation", "reason": "English"}\n```')
    verdict = rs.judge("আমি", ENGLISH, "m", "key", HINDI)
    assert verdict == {"verdict": "translation", "reason": "English"}
    assert sent[0]["model"] == "m" and "temperature" not in sent[0]
    assert sent[0]["messages"][1]["content"] == (
        f"SOURCE:\nআমি\n\nREFERENCE:\n{HINDI}\n\nOUTPUT:\n{ENGLISH}"
    )


@pytest.mark.parametrize(
    "reply", ['{"verdict": "great"}', "no json here", None, urllib.error.URLError("down")]
)
def test_a_failed_or_off_format_judge_leaves_the_clip_unjudged(monkeypatch, reply):
    _gateway(monkeypatch, reply)
    verdict = rs.judge(HINDI, ENGLISH, "m", "key")
    assert verdict["verdict"] is None and verdict["reason"]


def test_wilson_bounds_a_small_sample():
    assert rs.wilson(0, 0) == (0.0, 1.0)
    low, high = rs.wilson(3, 3)
    assert 0.4 < low < 0.6 and high == 1.0
    low, high = rs.wilson(5, 10)
    assert low < 0.5 < high


def test_paste_falls_back_the_way_choose_transcript_does():
    sent = rs.instruction("smart", "roman")
    assert rs.paste(HINDI, "  namaste duniya \n", sent) == "namaste duniya"
    assert rs.paste(HINDI, None, sent) == HINDI
    assert rs.paste(HINDI, " . ", sent) == HINDI
    assert rs.paste("", "namaste", sent) == ""
    assert rs.paste(HINDI, "Return only the cleaned transcript.", sent) == HINDI
    assert rs.paste(
        HINDI,
        "namaste. One output word per input word, same order, nothing added or dropped.",
        sent,
    ) == (HINDI)
    assert rs.paste(HINDI, "Done.", sent) == "Done."  # whole words: not inside "abandoned"


def _fleurs(monkeypatch, tmp_path, members: list[str]) -> list[str]:
    """Serve a fake FLEURS repo: a TSV naming four clips and a tarball holding `members`."""
    tsv = "\n".join(
        [
            f"1\ta.wav\t{HINDI}\tx",
            f"1\tb.wav\t{HINDI}\tx",  # the same sentence, another speaker
            "2\tc.wav\t\tx",  # no transcription
            f"3\td.wav\t{HINDI}\tx",
            f"4\te.wav\t{HINDI}\tx",
        ]
    )
    archive = io.BytesIO()
    with tarfile.open(fileobj=archive, mode="w:gz") as tar:
        for name in members:
            data = name.encode()
            info = tarfile.TarInfo(f"test/{name}")
            info.size = len(data)
            tar.addfile(info, io.BytesIO(data))
    opened = []

    def fake_open(url):
        opened.append(url)
        return io.BytesIO(tsv.encode() if url.endswith(".tsv") else archive.getvalue())

    monkeypatch.setattr(rs, "_open", fake_open)
    monkeypatch.setenv("XDG_CACHE_HOME", str(tmp_path))
    return opened


def test_clips_takes_one_clip_per_sentence_in_archive_order_and_caches_them(monkeypatch, tmp_path):
    opened = _fleurs(monkeypatch, tmp_path, ["zz.wav", "b.wav", "a.wav", "c.wav", "e.wav", "d.wav"])
    picked = rs.clips("bn_in", 2)
    assert [(r["id"], Path(r["audio"]).name) for r in picked] == [(1, "b.wav"), (4, "e.wav")]
    assert Path(picked[1]["audio"]).read_bytes() == b"e.wav"
    assert picked[0]["raw_transcription"] == HINDI
    assert opened == [
        f"{rs.FLEURS_FILES}/bn_in/test.tsv",
        f"{rs.FLEURS_FILES}/bn_in/audio/test.tar.gz",
    ]
    assert rs.clips("bn_in", 1) == picked[:1] and len(opened) == 2  # the cache answers
    assert [r["id"] for r in rs.clips("bn_in", 3)] == [1, 4, 3]  # tops up, keeping its order
    assert [r["id"] for r in rs.clips("bn_in", 9)] == [1, 4, 3]  # the archive ran out


def test_main_runs_every_arm_and_writes_the_outputs(monkeypatch, tmp_path, capsys):
    sent = []

    def transcribe(pcm, api_key, instruction, rewrite_mode):
        sent.append((pcm, rewrite_mode))
        if rewrite_mode == "fast":
            return {"text": HINDI, "llm_response": None, "llm_error": "timeout"}
        roman = instruction.endswith(rs.ROMAN_SCRIPT_RULE)
        return {"text": HINDI, "llm_response": "namaste duniya" if roman else HINDI}

    row = {"id": 1, "raw_transcription": HINDI, "audio": "/clips/1.wav"}
    monkeypatch.setattr(rs, "clips", lambda language, count: [row])
    monkeypatch.setattr(live, "require_tools", lambda: None)
    monkeypatch.setattr(live, "recorded", lambda url, directory: url.encode())
    monkeypatch.setattr(live, "transcribe", transcribe)
    judged = []

    def judge(verbatim, output, model, api_key, reference):
        judged.append((output, model))
        return {"verdict": "translation", "reason": "English"}

    monkeypatch.setattr(rs, "judge", judge)
    monkeypatch.setenv("ASSEMBLYAI_API_KEY", "key")
    out = tmp_path / "out.json"
    assert rs.main(["--languages", "hi_in", "--clips", "1", "--out", str(out)]) == 0

    assert sorted(sent) == [(b"/clips/1.wav", m) for m in ("fast", "fast", "smart", "smart")]
    results = json.loads(out.read_text(encoding="utf-8"))
    assert [(r["mode"], r["script"], r["passed"], r["fell_back"]) for r in results] == [
        ("smart", "native", True, False),
        ("smart", "roman", False, False),  # the judge called it a translation
        ("fast", "native", True, True),
        ("fast", "roman", False, True),
    ]
    assert judged == [("namaste duniya", rs.JUDGE_MODEL)]  # only the romanized output
    assert results[1]["judge"] == "translation" and results[3]["judge"] is None
    lines = capsys.readouterr().out.splitlines()
    assert (
        "hi_in smart roman    pass 0/1 (0%-79%)  latin 1.00  with marks 0  off length 0  "
        "fell back 0  llm_error 0  stt native 1.00  judge: translation 1"
    ) in lines
    line = (
        "hi_in fast roman     pass 0/1 (0%-79%)  latin 0.00  with marks 0  off length 0  "
        "fell back 1  llm_error 1  stt native 1.00"
    )
    assert line in lines
    assert (
        rs.main(["--languages", "hi_in", "--clips", "1", "--modes", "smart", "--judge", "none"])
        == 0
    )
    assert "judge" not in capsys.readouterr().out and len(judged) == 1
    assert rs.main(["--languages", "hi_in", "--clips", "1", "--modes", "fast"]) == 0
    assert line in capsys.readouterr().out.splitlines()


def test_main_needs_an_api_key(monkeypatch):
    monkeypatch.delenv("ASSEMBLYAI_API_KEY", raising=False)
    with pytest.raises(SystemExit, match="ASSEMBLYAI_API_KEY"):
        rs.main([])


def test_chat_retries_rate_limits_and_timeouts_then_answers(monkeypatch):
    replies = iter(
        [
            urllib.error.HTTPError("u", 429, "slow", {}, io.BytesIO(b"")),  # type: ignore[arg-type]
            TimeoutError("slow"),
            io.BytesIO(json.dumps({"choices": [{"message": {"content": None}}]}).encode()),
        ]
    )

    def urlopen(request, timeout):
        reply = next(replies)
        if isinstance(reply, Exception):
            raise reply
        return reply

    monkeypatch.setattr(urllib.request, "urlopen", urlopen)
    assert rs.chat("m", None, "hi", "key") == ""


def test_chat_raises_a_client_error_at_once_and_a_persistent_one_eventually(monkeypatch):
    calls = []

    def urlopen(request, timeout):
        calls.append(json.loads(request.data))
        raise urllib.error.HTTPError("u", 400, "bad", {}, io.BytesIO(b"no temperature"))  # type: ignore[arg-type]

    monkeypatch.setattr(urllib.request, "urlopen", urlopen)
    with pytest.raises(OSError, match="400 for m: no temperature"):
        rs.chat("m", "sys", "hi", "key")
    assert len(calls) == 1 and calls[0]["messages"][0] == {"role": "system", "content": "sys"}

    def down(request, timeout):
        calls.append(1)
        raise urllib.error.URLError("dns")

    monkeypatch.setattr(urllib.request, "urlopen", down)
    with pytest.raises(urllib.error.URLError):
        rs.chat("m", None, "hi", "key")
    assert len(calls) == 1 + rs.GATEWAY_ATTEMPTS


def test_main_writes_utf8_json_out_for_non_ascii_scripts(monkeypatch, tmp_path):
    out = tmp_path / "results.json"
    monkeypatch.setenv("ASSEMBLYAI_API_KEY", "key")
    monkeypatch.setattr(live, "require_tools", lambda: None)
    monkeypatch.setattr(rs, "clips", lambda lang, count: [])
    monkeypatch.setattr(rs, "run", lambda *a: {"hi_in": [{"output": "नमस्ते दुनिया"}]})
    monkeypatch.setattr(rs, "summarize", lambda results: ["ok"])
    assert rs.main(["--languages", "hi_in", "--out", str(out)]) == 0
    assert json.loads(out.read_text(encoding="utf-8")) == {"hi_in": [{"output": "नमस्ते दुनिया"}]}
