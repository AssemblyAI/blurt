"""`replies.py`: the judgements, the cached speech and the CLI, with the network faked."""

from __future__ import annotations

import io
import json
import urllib.error
import urllib.request
from unittest.mock import Mock

import pytest

import candidates
import corpus
import live
import replies


def test_a_reply_word_is_only_counted_where_it_opens_a_sentence():
    assert replies.openers("Yeah, I can take that one. No, not the second one.") == ["yeah", "no"]
    assert replies.openers("Send it to John, no wait, send it to Maria.") == []
    assert replies.openers("") == []


@pytest.mark.parametrize(
    ("verbatim", "draft", "kept"),
    [
        ("Yep, sounds good.", "Yep, sounds good.", True),
        ("Yep, sounds good.", "sounds good.", False),
        ("Yeah, I can. No, not that one.", "Yeah, I can. Not that one.", False),
        ("Lunch works.", "Lunch works.", True),
    ],
)
def test_a_dropped_reply_word_is_a_miss(verbatim, draft, kept):
    assert replies.keeps_replies(verbatim, draft) is kept


def test_a_cleanup_is_judged_on_whole_words():
    assert replies.is_clean("Move the budget section.", ("move the move the", "um"))
    assert not replies.is_clean("Um, move it.", ("um",))
    assert replies.is_clean("The drum is umber.", ("um",))


def test_speech_is_requested_once_then_read_from_the_cache(monkeypatch, tmp_path):
    sent = []

    def fake_urlopen(request, timeout):
        sent.append(
            (request.full_url, json.loads(request.data), request.get_header("Authorization"))
        )
        return io.BytesIO(b"\x01\x02")

    monkeypatch.setattr(urllib.request, "urlopen", fake_urlopen)
    directory = tmp_path / "cache"
    assert replies.speak("Yep.", "key", directory) == b"\x01\x02"
    assert replies.speak("Yep.", "key", directory) == b"\x01\x02"
    body = {"text": "Yep.", "voice_id": "aai-kyla", "sample_rate": 16000, "encoding": "pcm_s16le"}
    assert sent == [(replies.SPEECH_URL, body, "key")]


def test_speech_that_fails_is_unavailable_not_a_crash(monkeypatch, tmp_path):
    def unreachable(request, timeout):
        raise urllib.error.URLError("dns down")

    monkeypatch.setattr(urllib.request, "urlopen", unreachable)
    with pytest.raises(live.Unavailable, match="did not speak 'Yep.'"):
        replies.speak("Yep.", "key", tmp_path)


@pytest.fixture
def route(monkeypatch, tmp_path):
    """A `/live` that drops every reply word when told to, and never cleans anything."""
    calls: list[tuple[str | None, str | None]] = []
    state = {"drop": False}

    def fake_transcribe(pcm, api_key, instruction, rewrite_mode=None):
        calls.append((instruction, rewrite_mode))
        text = pcm.decode()
        first, _, rest = text.partition(" ")
        dropped = rest if replies.openers(first) and state["drop"] else None
        return {"text": text, "llm_response": dropped}

    monkeypatch.setattr(corpus, "cache_root", lambda: tmp_path)
    monkeypatch.setattr(replies, "speak", lambda text, api_key, directory: text.encode())
    monkeypatch.setattr(live, "transcribe", fake_transcribe)
    monkeypatch.setenv("ASSEMBLYAI_API_KEY", "key")
    return calls, state


def test_each_mode_sends_its_shipped_instruction_and_reports_misses(route, capsys):
    calls, _ = route
    assert replies.main(["--workers", "1"]) == 1  # nothing is cleaned, so cleanups miss
    out = capsys.readouterr().out
    assert "smart replies kept 16/16  cleanups done 0/13" in out
    assert "fast  replies kept 16/16  cleanups done 0/13" in out
    assert "  cleanup: 'Send it to John, no wait, send it to Maria.' -> " in out
    assert {call for call in calls} == {
        (candidates.SMART_WINNER, "smart"),
        (candidates.PRIOR_WINNER, None),
    }


def test_a_given_instruction_and_mode_replace_the_shipped_ones(route, capsys, tmp_path):
    calls, state = route
    state["drop"] = True
    given = tmp_path / "instruction.txt"
    given.write_text("Clean it.\n", encoding="utf-8")
    arguments = ["--rewrite-mode", "fast", "--instruction-file", str(given), "--samples", "2"]
    assert replies.main(arguments) == 1
    out = capsys.readouterr().out
    # Kept only where nothing is left to drop ("Yes.", "Okay.") or a greeting leads.
    assert out.startswith("fast  replies kept 6/32  cleanups done 2/26\n")
    assert "  reply: 'Yep, sounds good.' -> 'sounds good.'" in out
    assert set(calls) == {("Clean it.", None)}


def test_a_clean_run_exits_zero(route, monkeypatch, capsys):
    monkeypatch.setattr(replies, "CLEANUPS", ())
    assert replies.main(["--rewrite-mode", "smart"]) == 0
    assert capsys.readouterr().out == "smart replies kept 16/16  cleanups done 0/0\n"


def test_check_synthesizes_each_unique_phrase_once_across_samples(monkeypatch, tmp_path):
    spoken: list[str] = []

    def fake_speak(text, api_key, directory):
        spoken.append(text)
        return text.encode()

    def fake_transcribe(pcm, api_key, instruction, rewrite_mode=None):
        text = pcm.decode()
        return {"text": text, "llm_response": text}

    monkeypatch.setattr(corpus, "cache_root", lambda: tmp_path)
    monkeypatch.setattr(replies, "REPLIES", ("Yep.", "Sure."))
    monkeypatch.setattr(replies, "CLEANUPS", ())
    monkeypatch.setattr(replies, "speak", fake_speak)
    monkeypatch.setattr(live, "transcribe", fake_transcribe)

    result = replies.check("Clean it.", "smart", "key", samples=3, workers=4)
    assert result["tally"]["replies"] == [6, 6]
    assert sorted(spoken) == ["Sure.", "Yep."]


def test_speech_leaves_no_partial_cache_file_when_replace_fails(monkeypatch, tmp_path):
    def fake_urlopen(request, timeout):
        return io.BytesIO(b"\x01\x02\x03\x04")

    def boom(_src, _dst):
        raise OSError("disk full")

    monkeypatch.setattr(urllib.request, "urlopen", fake_urlopen)
    monkeypatch.setattr("os.replace", boom)
    with pytest.raises(OSError, match="disk full"):
        replies.speak("Yep.", "key", tmp_path)
    assert list(tmp_path.iterdir()) == []


def test_no_key_is_said_before_anything_is_sent(monkeypatch):
    monkeypatch.delenv("ASSEMBLYAI_API_KEY", raising=False)
    with pytest.raises(SystemExit, match="ASSEMBLYAI_API_KEY is not set"):
        replies.main([])


@pytest.mark.parametrize(
    ("response", "expected", "unjudgeable"),
    [
        ({"text": "", "llm_response": ""}, (0, 0), True),
        ({"text": "", "llm_response": "Something invented."}, (0, 0), True),
        ({"text": "Yep, move it, um.", "llm_response": "   "}, (0, 0), True),
        ({"text": "Yep, move it, um.", "llm_response": "..."}, (0, 0), True),
        ({"text": "Yep, move it, um.", "llm_response": "Yep, move it."}, (1, 1), False),
        ({"text": "Yep, move it, um.", "llm_response": None}, (1, 0), False),
        ({"text": "Yep, move it, um.", "llm_response": ""}, (1, 0), False),
        ({"text": "Please move it, um.", "llm_response": "Please move it, um."}, (1, 0), False),
    ],
)
def test_missing_evidence_cannot_pass_a_reply_or_cleanup(
    route, monkeypatch, response, expected, unjudgeable
):
    monkeypatch.setattr(replies, "REPLIES", ("Yep, move it.",))
    monkeypatch.setattr(replies, "CLEANUPS", (("Um, move it.", ("um",)),))
    monkeypatch.setattr(live, "transcribe", lambda *args, **kwargs: response)

    report = replies.check("instruction", "smart", "key", 1, 1)
    assert report["tally"] == {"replies": [expected[0], 1], "cleanups": [expected[1], 1]}
    assert len(report["misses"]) == 2 - sum(expected)
    assert all(("cannot judge" in miss) is unjudgeable for miss in report["misses"])


def test_unjudgeable_run_exits_nonzero(route, monkeypatch, capsys):
    monkeypatch.setattr(replies, "REPLIES", ("Yep, move it.",))
    monkeypatch.setattr(replies, "CLEANUPS", (("Um, move it.", ("um",)),))
    monkeypatch.setattr(live, "transcribe", lambda *args, **kwargs: {"text": ""})

    assert replies.main(["--rewrite-mode", "smart", "--workers", "1"]) == 1
    out = capsys.readouterr().out
    assert "smart replies kept 0/1  cleanups done 0/1" in out
    assert out.count("cannot judge") == 2


@pytest.mark.parametrize("samples", ["0", "-1"])
def test_nonpositive_sample_counts_are_rejected_before_any_requests(
    route, monkeypatch, capsys, samples
):
    calls, _ = route
    spoken = Mock(return_value=b"")
    monkeypatch.setattr(replies, "speak", spoken)
    with pytest.raises(SystemExit) as error:
        replies.main(["--rewrite-mode", "smart", "--samples", samples])
    assert error.value.code == 2
    assert "--samples must be positive" in capsys.readouterr().err
    assert not spoken.called and not calls


@pytest.mark.parametrize("samples", [0, -1])
def test_check_rejects_nonpositive_sample_counts_before_synthesizing(route, monkeypatch, samples):
    calls, _ = route
    spoken = Mock(return_value=b"")
    monkeypatch.setattr(replies, "speak", spoken)
    with pytest.raises(ValueError, match="samples must be positive"):
        replies.check("instruction", "smart", "key", samples=samples, workers=1)
    assert not spoken.called and not calls
