"""Offline tests for `roman_script.py`: the instruction mirror, the scores, and a faked run."""

from __future__ import annotations

import json
import re
from pathlib import Path

import pytest

import candidates
import corpus
import live
import roman_script as rs

HINDI = "नमस्ते दुनिया"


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
    }
    assert rs.score("kyā hāl", "")["marks"] == 2
    assert rs.score("क़िला", "")["marks"] == 0  # a nukta is not a Latin diacritic
    assert rs.score("", "")["letters"] == 0
    assert rs.score("NASA ne kaha", "NASA ने कहा")["english"] == 1.0
    assert rs.score("naasa ne kaha", "NASA ने कहा")["english"] == 0.0


@pytest.mark.parametrize(
    ("script", "text", "reference", "expected"),
    [
        ("native", HINDI, "", True),
        ("native", "namaste", "", False),
        ("native", "", "", False),
        ("roman", "namaste duniya", "", True),
        ("roman", "namasté", "", False),
        ("roman", "NASA ne kaha", "NASA ने कहा", True),
        ("roman", "naasa ne kaha", "NASA ने कहा", False),
        ("roman", HINDI, "", False),
    ],
)
def test_passes(script, text, reference, expected):
    assert rs.passes(script, rs.score(text, reference)) is expected


def test_paste_falls_back_the_way_choose_transcript_does():
    sent = rs.instruction("smart", "roman")
    assert rs.paste(HINDI, "  namaste duniya \n", sent) == "namaste duniya"
    assert rs.paste(HINDI, None, sent) == HINDI
    assert rs.paste(HINDI, " . ", sent) == HINDI
    assert rs.paste("", "namaste", sent) == ""
    assert rs.paste(HINDI, "Return only the cleaned transcript.", sent) == HINDI
    assert rs.paste(
        HINDI, "namaste. Keep English words as spoken, and do not translate.", sent
    ) == (HINDI)
    assert rs.paste(HINDI, "Done.", sent) == "Done."  # whole words: not inside "abandoned"


def _row(index: int, audio: bool = True) -> dict:
    return {
        "id": index,
        "raw_transcription": HINDI,
        "audio": [{"src": f"https://x/{index}.wav"}] if audio else None,
    }


def test_clips_skips_rows_without_audio_and_stops_at_count(monkeypatch):
    seen = []

    def rows(source, limit):
        seen.append(source)
        yield from [_row(1, audio=False), _row(2), _row(3), _row(4)]

    monkeypatch.setattr(corpus, "_rows_via_api", rows)
    assert [r["id"] for r in rs.clips("bn_in", 2)] == [2, 3]
    assert (seen[0].dataset, seen[0].config, seen[0].split) == ("google/fleurs", "bn_in", "test")
    assert not seen[0].cache_rows


def test_main_runs_every_arm_and_writes_the_outputs(monkeypatch, tmp_path, capsys):
    sent = []

    def transcribe(pcm, api_key, instruction, rewrite_mode):
        sent.append((pcm, rewrite_mode))
        if rewrite_mode == "fast":
            return {"text": HINDI, "llm_response": None, "llm_error": "timeout"}
        roman = instruction.endswith(rs.ROMAN_SCRIPT_RULE)
        return {"text": HINDI, "llm_response": "namaste duniya" if roman else HINDI}

    monkeypatch.setattr(corpus, "_rows_via_api", lambda source, limit: iter([_row(1)]))
    monkeypatch.setattr(live, "require_tools", lambda: None)
    monkeypatch.setattr(live, "recorded", lambda url, directory: url.encode())
    monkeypatch.setattr(live, "transcribe", transcribe)
    monkeypatch.setenv("ASSEMBLYAI_API_KEY", "key")
    out = tmp_path / "out.json"
    assert rs.main(["--languages", "hi_in", "--clips", "1", "--out", str(out)]) == 0

    assert sent == [(b"https://x/1.wav", m) for m in ("smart", "smart", "fast", "fast")]
    results = json.loads(out.read_text(encoding="utf-8"))
    assert [(r["mode"], r["script"], r["passed"], r["fell_back"]) for r in results] == [
        ("smart", "native", True, False),
        ("smart", "roman", True, False),
        ("fast", "native", True, True),
        ("fast", "roman", False, True),
    ]
    line = "hi_in fast roman     pass 0/1  latin 0.00  with marks 0  fell back 1  llm_error 1"
    assert line in capsys.readouterr().out.splitlines()
    assert rs.main(["--languages", "hi_in", "--clips", "1", "--modes", "fast"]) == 0
    assert line in capsys.readouterr().out.splitlines()


def test_main_needs_an_api_key(monkeypatch):
    monkeypatch.delenv("ASSEMBLYAI_API_KEY", raising=False)
    with pytest.raises(SystemExit, match="ASSEMBLYAI_API_KEY"):
        rs.main([])
