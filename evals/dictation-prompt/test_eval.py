"""Offline tests for the corpus and scoring halves of the eval.

These need no network and no API key: they pin the properties the results depend
on — that injection is deterministic and additive, that the metric bottoms out and
tops out where it should, that de-tagging turns annotation conventions into
transcript text, and that the splits are disjoint. Run with:

    python3 -m pytest evals/dictation-prompt/test_eval.py
"""

from __future__ import annotations

import importlib.util
import io
import json
import os
import pathlib
import re
import sys
import time

import pytest

import candidates
import corpus
import live
import metrics
import optimize_cleanup_prompt as cli
import progress
from conftest import config_of, http_error, recording_into, va_row
from disfluency import inject

SENTENCE = (
    "The build failed because the signing certificate expired over the weekend "
    "and nobody noticed until Monday morning."
)


def disfluent(reference: str, **kwargs) -> str:
    return inject(reference, **kwargs)[0]


# --------------------------------------------------------------------------
# Disfluency injection
# --------------------------------------------------------------------------


def test_injection_is_deterministic_for_a_seed():
    assert inject(SENTENCE, seed=11, severity=0.5) == inject(SENTENCE, seed=11, severity=0.5)


def test_different_seeds_produce_different_utterances():
    assert len({disfluent(SENTENCE, seed=seed, severity=0.5) for seed in range(12)}) > 1


def test_severity_zero_leaves_the_reference_alone():
    assert inject(SENTENCE, seed=3, severity=0.0) == (SENTENCE, ())


def test_severity_out_of_range_is_rejected():
    with pytest.raises(ValueError):
        inject(SENTENCE, seed=3, severity=1.5)


def test_higher_severity_injects_more():
    light = len(disfluent(SENTENCE, seed=5, severity=0.15).split())
    heavy = len(disfluent(SENTENCE, seed=5, severity=0.9).split())
    assert heavy > light


def test_injection_only_adds_tokens():
    """Every reference word must survive, in order — the eval's ceiling depends on it."""
    for seed in range(40):
        produced = disfluent(SENTENCE, seed=seed, severity=0.8)
        alignment = metrics.align(metrics.normalize(SENTENCE), metrics.normalize(produced))
        assert alignment.deletions == 0, produced
        assert alignment.substitutions == 0, produced


def test_the_pronoun_i_keeps_its_capital_everywhere():
    """A real transcript never writes a lone lowercase i — not mid-utterance, not in a
    re-run filler — so the injector may not either. `i` here can only come from the
    reference's own `I`/`I'm`, since nothing else in the fixture produces one."""
    for seed in range(120):
        for reference in ("I think I should leave now.", "I'm sure I mean well."):
            produced = disfluent(reference, seed=seed, severity=1.0)
            for token in produced.split():
                shape = token.strip(",.!?;:\u2014-")
                assert shape != "i" and not shape.startswith("i'"), produced


def test_an_inserted_opener_still_drops_the_sentence_capital():
    """The I-exemption is for the pronoun, not a reprieve for ordinary words."""
    for seed in range(120):
        produced, operations = inject("The cat sat there.", seed=seed, severity=1.0)
        if "opener" in operations:
            assert " The " not in f" {produced} ", produced
            break
    else:
        raise AssertionError("no opener fired in 120 seeds at severity 1.0")


def test_strip_formatting_removes_case_and_punctuation():
    text, operations = inject(SENTENCE, seed=2, severity=0.3, strip_formatting=True)
    assert text == text.lower()
    assert "." not in text
    assert "strip_formatting" in operations


# --------------------------------------------------------------------------
# Metrics
# --------------------------------------------------------------------------


def test_identical_text_scores_perfectly():
    scored = metrics.score(SENTENCE, SENTENCE)
    assert scored.content == scored.format == scored.blend == 1.0


def test_case_and_punctuation_split_the_two_axes():
    scored = metrics.score("Ship it on Friday.", "ship it on friday")
    assert scored.content == 1.0
    assert scored.format < 1.0


def test_a_perfect_cleanup_beats_the_uncleaned_transcript():
    messy = disfluent(SENTENCE, seed=9, severity=0.7)
    assert metrics.score(SENTENCE, SENTENCE).blend > metrics.score(SENTENCE, messy).blend


def test_worse_than_silence_scores_below_zero_and_stays_ordered():
    """Flattening every catastrophe to 0.0 left GEPA's per-example front unable to rank them."""
    mild = metrics.from_error_rate(1.2)
    bad = metrics.from_error_rate(2.9)
    catastrophic = metrics.from_error_rate(4.3)
    assert 0.0 > mild > bad > catastrophic > metrics.WORST_SCORE


def test_the_normal_range_is_untouched_so_old_numbers_still_compare():
    """The change may only add ordering below zero; a 0.848 run has to stay 0.848."""
    for rate in (0.0, 0.15, 0.5, 0.99, 1.0):
        assert metrics.from_error_rate(rate) == 1.0 - rate


def test_the_two_pieces_meet_without_a_step():
    """A discontinuity at WER 1 would be a ledge for the optimizer to sit on.

    Both sides have slope -1 there, so across a 2e-of-nothing window the outputs may
    differ by about that much and no more — a step would show as a constant offset
    surviving however small the window gets.
    """
    assert metrics.from_error_rate(1.0) == 0.0
    for epsilon in (1e-3, 1e-5, 1e-7):
        gap = metrics.from_error_rate(1 - epsilon) - metrics.from_error_rate(1 + epsilon)
        assert gap == pytest.approx(2 * epsilon, rel=1e-3), epsilon


def test_the_tail_is_bounded_so_a_crash_can_still_be_the_worst_outcome():
    """GEPA scores a failed rollout with a fixed value; real output must not sink past it."""
    assert metrics.from_error_rate(1e6) >= metrics.WORST_SCORE


def test_empty_hypothesis_is_exactly_zero():
    """Zero keeps its meaning: as bad as saying nothing, which is a WER of exactly 1."""
    assert metrics.score(SENTENCE, "").content == 0.0


def test_alignment_reports_the_actual_diff():
    alignment = metrics.align(["ship", "it", "friday"], ["um", "ship", "it", "monday"])
    assert (alignment.insertions, alignment.substitutions, alignment.deletions) == (1, 1, 0)
    assert "um" in alignment.inserted
    assert ("friday", "monday") in alignment.substituted


@pytest.mark.parametrize(
    ("reference", "hypothesis", "expected"),
    [
        (["go", "go"], ["go", "go"], metrics.Alignment(2, (), (), ())),
        # The shared suffix fixes the rightmost copies; trimming the prefix
        # instead would incorrectly move the extra "go" to the end.
        (["go", "go"], ["go", "go", "go"], metrics.Alignment(2, (), (), ("go",), (0,))),
        (["go", "go", "go"], ["go", "go"], metrics.Alignment(3, (), ("go",), ())),
        (
            ["ship", "it", "today"],
            ["send", "it", "today"],
            metrics.Alignment(3, (("ship", "send"),), (), ()),
        ),
        (
            ["send", "it", "today"],
            ["send", "um", "it", "today"],
            metrics.Alignment(3, (), (), ("um",), (1,)),
        ),
    ],
)
def test_align_preserves_edit_positions_and_reference_length_with_a_shared_suffix(
    reference, hypothesis, expected
):
    assert metrics.align(reference, hypothesis) == expected


def test_unknown_axis_is_rejected():
    with pytest.raises(ValueError):
        metrics.score(SENTENCE, SENTENCE).value("vibes")


def test_mean_of_no_scores_is_zero_on_every_axis():
    assert metrics.mean([]) == dict.fromkeys(metrics.AXES, 0.0)


# --------------------------------------------------------------------------
# False starts — the one disfluency the score charges more than one error for
# --------------------------------------------------------------------------

#: A pair carrying one abandoned phrase and one hedge, far enough apart to be separate
#: runs, so a hypothesis can leave exactly one surplus word of either kind in and the
#: two be compared directly. "we walked-" is abandoned (the cut-off says so); the "um"
#: later in the sentence is a run of its own and stays a plain leftover.
ABANDONED = ("we drove to the coast on friday", "we walked- we drove to the um coast on friday")


def test_an_abandoned_word_left_in_costs_more_than_a_hedge_left_in():
    """The whole point: one leftover word, two very different mistakes.

    Both hypotheses add exactly one token the reference does not have, so plain WER
    scores them identically — which is what left the search free to spend its
    instruction budget on filler and ignore the hard case.
    """
    reference, spoken = ABANDONED
    hedge = metrics.score(reference, "um we drove to the coast on friday", spoken)
    abandoned = metrics.score(reference, "walked we drove to the coast on friday", spoken)
    assert hedge.content_alignment.insertions == abandoned.content_alignment.insertions == 1
    assert not hedge.uncorrected_false_starts
    assert abandoned.uncorrected_false_starts == ("walked",)
    # Exactly the surcharge, over the reference's five words — the arithmetic, not
    # merely the direction, since the direction would survive any weight above 1.
    extra = (metrics.FALSE_START_WEIGHT - 1) / len(reference.split())
    assert hedge.content - abandoned.content == pytest.approx(extra)


def test_the_surcharge_reaches_both_axes():
    """Exempting formatting would dilute the weighting by 30% under the default blend."""
    reference, spoken = ABANDONED
    left_in = metrics.score(reference, "walked we drove to the coast on friday", spoken)
    removed = metrics.score(reference, reference, spoken)
    assert left_in.content < removed.content
    assert left_in.format < removed.format
    assert left_in.blend < removed.blend


def test_without_the_input_the_score_is_plain_wer():
    """Which leftovers were abandoned is a fact about what was said, not about the pair.

    So a two-argument call cannot know it, and must not guess: it scores the way the
    harness scored everything before this weighting existed.
    """
    reference, spoken = ABANDONED
    hypothesis = "walked we drove to the coast on friday"
    assert (
        metrics.score(reference, hypothesis).content
        > metrics.score(reference, hypothesis, spoken).content
    )
    assert metrics.score(reference, hypothesis).uncorrected_false_starts == ()


def test_a_clean_cleanup_is_still_perfect_with_the_input_supplied():
    """The surcharge may only punish what was left in; removing it all is still 1.0."""
    reference, spoken = ABANDONED
    assert metrics.score(reference, reference, spoken).content == 1.0
    assert metrics.score(reference, reference, spoken).uncorrected_false_starts == ()


def test_a_cut_off_word_condemns_the_whole_span_it_sits_in():
    """ "we wouldn't" is only recognizable as abandoned by the "ha-" beside it.

    Which is why the classifier works in runs: charging the fragment alone would price
    a three-word abandoned clause as a one-word slip.
    """
    tokens = metrics.false_start_tokens(
        "we wouldn't ha- we wouldn't have them", "we wouldn't have them"
    )
    assert set(tokens) == {"we", "wouldnt", "ha"}


def test_the_corpus_own_cut_off_convention_is_recognized():
    """nyra ships `th*`, which the loader rewrites to `th-` — the same signal."""
    verbatim = corpus._detag_nyra("we should go on th* Thursday")
    assert metrics.false_start_tokens(verbatim, "we should go on Thursday") == ("th",)


def test_a_repeated_phrase_is_a_stammer_not_an_abandonment():
    """The speaker said it again rather than changing course, so it is not triple-charged."""
    assert metrics.false_start_tokens("it was it was really really bad", "it was really bad") == ()


def test_hesitation_is_never_an_abandonment_however_many_words_it_runs_to():
    """Otherwise "you know" and "okay so" would be charged as abandoned phrases."""
    for spoken in (
        "um ship it on friday",
        "you know ship it on friday",
        "okay so ship it on friday",
        "ship it on, I mean, friday",
    ):
        assert metrics.false_start_tokens(spoken, "ship it on friday") == (), spoken


def test_the_injectors_palette_is_all_known_hesitation():
    """A filler the scorer does not know as one reads as an abandoned phrase.

    Two words of unrecognized hedging is exactly the shape `_is_abandoned` treats as a
    false start, so adding "at the end of the day" to the injector without telling
    `metrics.HESITATIONS` would triple the weight of its own filler.
    """
    from disfluency import FILLERS, OPENERS

    unknown = {
        word
        for phrase in (*FILLERS, *OPENERS)
        for word in metrics.normalize(phrase)
        if word not in metrics.HESITATIONS
    }
    assert unknown == set()


def test_insertion_positions_line_up_with_the_inserted_tokens():
    """The classifier indexes the spoken side with these; an off-by-one mislabels spans."""
    hypothesis = ["um", "ship", "it", "later", "on", "friday"]
    alignment = metrics.align(["ship", "it", "on", "friday"], hypothesis)
    assert len(alignment.inserted_positions) == alignment.insertions
    assert [hypothesis[i] for i in alignment.inserted_positions] == list(alignment.inserted)


# --------------------------------------------------------------------------
# Feedback — derived from the pair, not from a fixed filler list
# --------------------------------------------------------------------------


def test_feedback_names_a_leftover_word_that_came_from_the_input():
    reference, source = "Ship it on Friday.", "Um, ship it on Friday."
    hypothesis = "Um, ship it on Friday."
    note = metrics.feedback(reference, source, metrics.score(reference, hypothesis))
    assert "left disfluencies" in note
    assert "um" in note.lower()


def test_feedback_distinguishes_invented_words_from_leftover_ones():
    """A word in neither the input nor the target is a hallucination, not a leftover."""
    reference, source = "Ship it on Friday.", "Ship it on Friday."
    hypothesis = "Ship it on Friday urgently."
    note = metrics.feedback(reference, source, metrics.score(reference, hypothesis))
    assert "added words that were not in the transcript" in note
    assert "left disfluencies" not in note


def test_feedback_works_for_disfluencies_no_filler_list_would_contain():
    """The corpus decides what a disfluency is — real transcripts aren't enumerable."""
    reference = "We should go on Thursday."
    source = "We should uhh go on go on Thursday."
    hypothesis = "We should uhh go on Thursday."
    note = metrics.feedback(reference, source, metrics.score(reference, hypothesis))
    assert "uhh" in note


def test_feedback_names_an_abandoned_span_apart_from_ordinary_leftovers():
    """A reflector shown one undifferentiated list cannot tell which words cost triple."""
    reference, spoken = ABANDONED
    note = metrics.feedback(
        reference,
        spoken,
        metrics.score(reference, "walked we drove to the um coast on friday", spoken),
    )
    assert "abandoned false start" in note
    assert "walked" in note.split("left disfluencies")[0]
    # The hedge is still reported, and still reported as the cheaper mistake.
    assert "left disfluencies in the output: um" in note


def test_feedback_names_dropped_content():
    reference, source = "Ship the revised build on Friday.", "Ship the revised build on Friday."
    hypothesis = "Ship on Friday."
    note = metrics.feedback(reference, source, metrics.score(reference, hypothesis))
    assert "dropped content words" in note


def test_feedback_on_a_perfect_cleanup_is_not_empty():
    note = metrics.feedback(SENTENCE, SENTENCE, metrics.score(SENTENCE, SENTENCE))
    assert note.strip()


# --------------------------------------------------------------------------
# De-tagging real corpus conventions
# --------------------------------------------------------------------------


def test_detag_rewrites_the_nyra_conventions():
    verbatim = "I mean we we [UH] should go on th* Thursday [laughter]"
    assert corpus._detag_nyra(verbatim) == "I mean we we uh should go on th- Thursday"


def test_detag_keeps_spoken_fillers_and_drops_sound_events():
    assert corpus._detag_nyra("[UM] okay [breath] then") == "um okay then"


def test_detag_leaves_ordinary_text_alone():
    assert corpus._detag_nyra("we should go on Thursday") == "we should go on Thursday"


# --------------------------------------------------------------------------
# Corpus loading
# --------------------------------------------------------------------------


def test_builtin_corpus_loads_offline_and_injects():
    loaded = corpus.load(source="builtin", limit=5, seed=1)
    assert len(loaded) == 5
    assert loaded.detail["injected"] is True
    assert all(u.operations for u in loaded.utterances)
    assert loaded.disfluent_fraction == 1.0


def test_paired_sources_are_registered_with_both_columns():
    for key in ("nyra", "voicearena"):
        source = corpus.SOURCES[key]
        assert source.is_paired
        assert len(source.fields) == 2


def test_split_override_reaches_the_loader(monkeypatch):
    """Large runs need `train`; the held-out splits are only a few hundred rows."""
    seen = {}

    def fake_rows(spec, limit):
        seen["split"] = spec.split
        return iter(())

    monkeypatch.setattr(corpus, "_rows_via_api", fake_rows)
    with pytest.raises(RuntimeError):  # no rows, so the corpus is empty
        corpus.load(source="nyra", limit=5, split="train")
    assert seen["split"] == "train"


def test_split_defaults_to_the_sources_own_choice(monkeypatch):
    seen = {}

    def fake_rows(spec, limit):
        seen["split"] = spec.split
        return iter(())

    monkeypatch.setattr(corpus, "_rows_via_api", fake_rows)
    with pytest.raises(RuntimeError):
        corpus.load(source="nyra", limit=5)
    assert seen["split"] == corpus.SOURCES["nyra"].split


def test_every_registered_source_is_paired():
    """Reference-only sources score disfluencies this repo invented, not ones speakers made.

    `google/fleurs` was the last of them and was removed: read speech has no disfluent
    side, so the injector's filler list doubled as the answer key. Injection survives
    only for `--source builtin`, the offline smoke path.
    """
    assert all(s.is_paired for s in corpus.SOURCES.values())


def test_unknown_source_is_rejected():
    with pytest.raises(ValueError):
        corpus.load(source="nope", limit=5)


def test_injection_sources_require_punctuated_references():
    assert corpus._usable_reference(
        "Long enough and ends properly right here now.", for_injection=True
    )
    assert not corpus._usable_reference(
        "no terminal punctuation on this one here", for_injection=True
    )
    assert not corpus._usable_reference("Too short.", for_injection=True)


def test_paired_sources_accept_short_unpunctuated_references():
    """Real conversational targets are neither long nor punctuated."""
    assert corpus._usable_reference("we should go on thursday", for_injection=False)


def test_jsonl_accepts_pairs_and_bare_references(tmp_path):
    path = tmp_path / "refs.jsonl"
    path.write_text(
        '{"disfluent": "um ship it on friday", "reference": "Ship it on Friday."}\n'
        "Please send the revised figures over before tomorrow's review meeting.\n",
        encoding="utf-8",
    )
    loaded = corpus.load(jsonl=str(path), limit=10, seed=1)
    assert loaded.source == "jsonl"
    assert len(loaded) == 2
    # The supplied pair is kept verbatim; the bare reference gets injected.
    assert loaded.utterances[0].disfluent == "um ship it on friday"
    assert loaded.utterances[1].disfluent != loaded.utterances[1].reference


def test_corpus_deduplicates_by_reference():
    loaded = corpus.load(source="builtin", limit=100, seed=1)
    assert len({u.reference for u in loaded.utterances}) == len(loaded)


# --------------------------------------------------------------------------
# Splitting, floors, and axis resolution
# --------------------------------------------------------------------------


def test_splits_are_disjoint_and_complete():
    loaded = corpus.load(source="builtin", limit=12, seed=4)
    train, dev, test = corpus.split(list(loaded.utterances), 4, 0.3, 0.3)
    everything = train + dev + test
    assert len(everything) == len(loaded)
    assert len({u.reference for u in everything}) == len(loaded)


def test_splitting_is_stable_for_a_seed():
    loaded = corpus.load(source="builtin", limit=12, seed=4)
    first = corpus.split(list(loaded.utterances), 4, 0.3, 0.3)
    second = corpus.split(list(loaded.utterances), 4, 0.3, 0.3)
    assert [u.reference for u in first[2]] == [u.reference for u in second[2]]


def test_no_cleanup_floor_sits_below_a_perfect_cleanup():
    loaded = corpus.load(source="builtin", limit=12, seed=6, severity=0.5)
    floor = corpus.no_cleanup_floor(list(loaded.utterances))
    assert 0.0 < floor["blend"] < 1.0


def test_the_no_cleanup_floor_is_charged_the_surcharge_like_everything_else():
    """The floor is a candidate that deleted nothing, so it keeps every false start.

    It has to be measured on the same objective the candidates are, or "how much work
    is there to do" is answering a different question than the score does.
    """
    rows = list(corpus.load(source="builtin", limit=12, seed=6, severity=0.5).utterances)
    unweighted = metrics.mean([metrics.score(u.reference, u.disfluent) for u in rows])
    assert corpus.no_cleanup_floor(rows)["content"] < unweighted["content"]


def test_the_utterance_carries_both_sides_into_the_score():
    """The helper exists so no call site has to remember the input; check it passes it."""
    reference, spoken = ABANDONED
    utterance = corpus.Utterance(reference=reference, disfluent=spoken)
    hypothesis = "walked we drove to the coast on friday"
    assert utterance.scored(hypothesis) == metrics.score(reference, hypothesis, spoken)
    assert utterance.scored(hypothesis).uncorrected_false_starts == ("walked",)


def _corpus(measurable: bool) -> corpus.Corpus:
    return corpus.Corpus(
        utterances=(), source="a-corpus", detail={}, formatting_is_measurable=measurable
    )


def test_unmeasurable_formatting_downgrades_blend_to_content():
    assert cli.resolve_axis("blend", _corpus(False)) == "content"
    assert cli.resolve_axis("content", _corpus(False)) == "content"


def test_explicit_format_axis_is_refused_when_it_cannot_be_measured():
    with pytest.raises(SystemExit):
        cli.resolve_axis("format", _corpus(False))


def test_measurable_formatting_keeps_the_requested_axis():
    assert all(cli.resolve_axis(axis, _corpus(True)) == axis for axis in metrics.AXES)


def test_the_repaired_repackaging_can_measure_formatting():
    """Recased targets are the whole reason this repackaging is the one kept.

    Its upstream, `amaai-lab/DisfluencySpeech`, builds its clean side by stripping
    markup mechanically, which leaves the word after a removed span lowercase — so
    formatting there scores a correct cleanup as wrong.
    """
    assert corpus.SOURCES["nyra"].formatting_is_measurable


def test_the_paired_source_reads_both_repackaged_columns_and_undoes_its_markup():
    source = corpus.SOURCES["nyra"]
    assert (source.input_field, source.target_field) == (
        "verbatim_transcript",
        "intended_transcript",
    )
    # Unlike its upstream, this side is written in the corpus's own conventions
    # (`[UH]`, `[laughter]`, `th*`), so it has to be rewritten as transcript text.
    assert source.detag is corpus._detag_nyra


# --------------------------------------------------------------------------
# Hugging Face auth
# --------------------------------------------------------------------------


def test_env_token_is_used(monkeypatch):
    monkeypatch.setenv("HF_TOKEN", "hf_from_env")
    assert corpus.hf_token() == "hf_from_env"


def test_legacy_env_name_still_works(monkeypatch):
    monkeypatch.delenv("HF_TOKEN", raising=False)
    monkeypatch.setenv("HUGGING_FACE_HUB_TOKEN", "hf_legacy")
    assert corpus.hf_token() == "hf_legacy"


def test_cli_login_token_file_is_read(monkeypatch, tmp_path):
    """`hf auth login` writes a file, not a variable — the thing people actually run."""
    monkeypatch.delenv("HF_TOKEN", raising=False)
    monkeypatch.delenv("HUGGING_FACE_HUB_TOKEN", raising=False)
    monkeypatch.delenv("HF_TOKEN_PATH", raising=False)
    monkeypatch.setenv("HF_HOME", str(tmp_path))
    (tmp_path / "token").write_text("hf_from_login\n", encoding="utf-8")
    assert corpus.hf_token() == "hf_from_login"


def test_explicit_token_path_is_honoured(monkeypatch, tmp_path):
    monkeypatch.delenv("HF_TOKEN", raising=False)
    monkeypatch.delenv("HUGGING_FACE_HUB_TOKEN", raising=False)
    path = tmp_path / "elsewhere"
    path.write_text("hf_explicit", encoding="utf-8")
    monkeypatch.setenv("HF_TOKEN_PATH", str(path))
    assert corpus.hf_token() == "hf_explicit"


def test_env_token_wins_over_the_login_file(monkeypatch, tmp_path):
    monkeypatch.setenv("HF_HOME", str(tmp_path))
    (tmp_path / "token").write_text("hf_from_login", encoding="utf-8")
    monkeypatch.setenv("HF_TOKEN", "hf_from_env")
    assert corpus.hf_token() == "hf_from_env"


def test_no_token_anywhere_is_not_an_error(monkeypatch, tmp_path):
    """Anonymous access still works — it is only rate limited."""
    monkeypatch.delenv("HF_TOKEN", raising=False)
    monkeypatch.delenv("HUGGING_FACE_HUB_TOKEN", raising=False)
    monkeypatch.delenv("HF_TOKEN_PATH", raising=False)
    monkeypatch.setenv("HF_HOME", str(tmp_path / "empty"))
    assert corpus.hf_token() is None


def test_blank_token_file_is_ignored(monkeypatch, tmp_path):
    monkeypatch.delenv("HF_TOKEN", raising=False)
    monkeypatch.delenv("HUGGING_FACE_HUB_TOKEN", raising=False)
    monkeypatch.delenv("HF_TOKEN_PATH", raising=False)
    monkeypatch.setenv("HF_HOME", str(tmp_path))
    (tmp_path / "token").write_text("   \n", encoding="utf-8")
    assert corpus.hf_token() is None


# --------------------------------------------------------------------------
# Progress meter
# --------------------------------------------------------------------------


class _Pipe(io.StringIO):
    """A stream that is explicitly not a terminal."""

    def isatty(self) -> bool:
        return False


class _Terminal(io.StringIO):
    def isatty(self) -> bool:
        return True


def test_piped_output_uses_newlines_not_carriage_returns():
    """A log file full of \r is one unreadable line — the failure mode to avoid."""
    stream = _Pipe()
    meter = progress.Progress(20, "work", stream=stream)
    for _ in range(20):
        meter.tick()
    meter.close()
    assert "\r" not in stream.getvalue()
    assert stream.getvalue().count("\n") > 1


def test_piped_output_reports_deciles_not_every_tick():
    stream = _Pipe()
    meter = progress.Progress(100, "work", stream=stream)
    for _ in range(100):
        meter.tick()
    # Ten deciles, not a hundred lines.
    assert stream.getvalue().count("progress ") == 10


def test_terminal_output_rewrites_one_line_in_place():
    stream = _Terminal()
    meter = progress.Progress(10, "work", stream=stream)
    for _ in range(10):
        meter.tick()
    body = stream.getvalue()
    assert body.count("\r") >= 10
    assert "█" in body


@pytest.mark.parametrize("columns", [80, 150])
def test_terminal_progress_fits_one_row_and_clears_it(monkeypatch, columns):
    # A terminal wraps a line at its width. Reserve the last column so even
    # autowrap terminals remain on the same row for the next carriage return.
    monkeypatch.setattr("shutil.get_terminal_size", lambda: os.terminal_size((columns, 24)))
    stream = _Terminal()
    meter = progress.Progress(2, stream=stream)
    meter.tick("long candidate name " * 20)
    meter.tick("short")
    meter.close()
    first, second, cleared, final = stream.getvalue().split("\r")[1:]
    assert len(first) == len(second) == len(cleared) == columns - 1
    assert "elapsed " in first and "eta " in first
    assert "long candidate" not in second
    assert not cleared.strip()
    assert "done in " in final


def test_meter_reaches_exactly_the_total_and_never_exceeds_it():
    stream = _Pipe()
    meter = progress.Progress(5, stream=stream)
    for _ in range(9):  # more ticks than units, e.g. a retry
        meter.tick()
    assert meter.done == 5


def test_zero_total_does_not_divide_by_zero():
    meter = progress.Progress(0, stream=_Pipe())
    meter.tick()
    meter.close()


def test_a_labelled_meter_announces_the_work_and_reports_when_it_finishes():
    stream = io.StringIO()
    with progress.Progress(3, "Scoring", stream=stream) as meter:
        meter.tick()
    body = stream.getvalue()
    assert body.startswith("\nScoring — 3 model calls\n")
    assert body.endswith("s\n") and "  Scoring in " in body
    assert "\r" not in body


def test_an_unlabelled_meter_on_a_terminal_clears_its_line_and_says_done(monkeypatch):
    monkeypatch.setattr("shutil.get_terminal_size", lambda: os.terminal_size((80, 24)))
    stream = _Terminal()
    with progress.Progress(2, stream=stream) as meter:
        meter.tick("x")
    body = stream.getvalue()
    assert "model calls" not in body
    assert "\r" + " " * 79 + "\r" in body
    assert "  done in " in body


def test_eta_is_unknown_before_the_first_tick():
    assert progress.Progress(10, stream=_Pipe())._eta() == "—"


def test_durations_read_at_a_glance():
    assert progress._duration(18) == "18s"
    assert progress._duration(262) == "4m22s"
    assert progress._duration(3720) == "1h02m"


@pytest.mark.skipif(
    importlib.util.find_spec("dspy") is None, reason="the only test that needs DSPy installed"
)
def test_a_failing_example_still_advances_the_meter():
    """A meter that stalls on the first failure is worse than no meter."""
    # The one test in this file that needs DSPy installed: `_Ticking` subclasses
    # `dspy.Module` (that is what lets `dspy.Parallel` call it), so it can't move
    # out of the DSPy-only module and be tested from a bare interpreter. Skip
    # rather than fail where DSPy is absent — every other test here, and
    # `--dry-run`, still run on the standard library alone, which is what lets
    # scripts/check.sh gate on this suite.
    pytest.importorskip("dspy")
    ticks = []

    class Boom:
        def __call__(self, **_):
            raise RuntimeError("upstream refused")

    import program as program_module

    wrapped = program_module._Ticking(Boom(), lambda: ticks.append(1))
    with pytest.raises(RuntimeError):
        wrapped(raw_transcript="x")
    assert ticks == [1]


# --------------------------------------------------------------------------
# Candidates and the offline guarantee
# --------------------------------------------------------------------------


def test_the_baseline_is_the_best_instruction_we_have():
    """The bar a search must clear is what we would otherwise ship, not a floor."""
    assert candidates.BASELINE == "prior-winner"
    assert candidates.CANDIDATES[candidates.BASELINE] == candidates.PRIOR_WINNER


def test_the_guessed_default_survives_as_a_floor_and_is_labelled_a_guess():
    """It guesses the server's wording and runs on our stand-in model — say so.

    It stopped being `BASELINE` once a measured instruction existed to compare
    against, but beating a terse instruction is still the cheapest sign that a corpus
    and model pairing can tell instructions apart at all.
    """
    assert "guessed-default" in candidates.CANDIDATES
    assert "guess" in candidates.__doc__.lower()


def test_every_candidate_instruction_is_shippable():
    assert candidates.BASELINE in candidates.CANDIDATES
    for name, instruction in candidates.CANDIDATES.items():
        assert instruction.strip(), name
        # The eval's own, tighter bound that is the eval's own: a hand-written candidate is a
        # single readable instruction. `prior-winner` and `smart-winner` are exempt: not
        # hand-written — they are the shipped instructions (`BASELINES`), and their
        # length is the API's business, not a style rule's.
        if name not in candidates.BASELINES:
            assert len(instruction) < 1000, name


def test_the_prior_winner_is_a_candidate():
    assert candidates.PRIOR_WINNER in candidates.CANDIDATES.values()


def test_the_instruction_field_is_no_longer_capped():
    """Re-probed 2026-11-18: 49152 characters accepted in Fast and in Smart.

    The gate, the preamble and the pre-flight check carried a 2048-character cap until
    then; none of them may grow one back without a fresh probe saying it exists.
    """
    long = f"{SAFE} " + "Delete the disfluencies. " * 400
    assert len(long) > 2048
    assert candidates.objections(long, fields=()) == []
    assert not hasattr(candidates, "INSTRUCTION_CHARACTER_CAP")


def test_the_compressed_winner_kept_the_product_critical_safeguards():
    """Compression cut duplicates; these three clauses are not negotiable.

    Dictating "what time is it?" into a text field has to paste the question back,
    not an answer to it — an instruction-following model handed a bare transcript
    will otherwise treat it as a request. Same for translation: non-English speech
    has to survive as spoken. These were asserted on the Swift constant before the
    revert; they live here now.
    """
    # answer/translate are covered by `missing_safeguards` (by stem, so they survive
    # rephrasing); "rephrase" is deliberately not in REQUIRED_SAFEGUARDS, so it is the
    # one this has to assert itself.
    assert candidates.missing_safeguards(candidates.PRIOR_WINNER) == []
    assert "rephrase" in candidates.PRIOR_WINNER


def test_the_seed_carries_no_dangling_rule_numbering():
    """The numbered block was dropped whole, so no orphaned "2." should survive."""
    body = [line for line in candidates.PRIOR_WINNER.split("\n") if line.strip()]
    assert not [line for line in body if re.match(r"^\d+\. ", line)]


def test_a_long_candidate_does_not_stop_the_run(monkeypatch):
    monkeypatch.setitem(candidates.CANDIDATES, "long", "x" * 5000)
    cli.check_candidates()


def test_candidate_check_passes_as_shipped():
    cli.check_candidates()


def test_describe_length_reports_length_without_any_cap_warning():
    """Neither the API nor the app caps the field, so a long winner draws no warning."""
    assert cli.describe_length("x" * 2737) == "2737 chars"


def test_the_feedback_reports_only_the_axis_being_selected_on():
    """Naming an axis nobody selects on points the search at noise.

    A corpus whose target casing is a mechanical artifact makes the harness degrade
    `blend` to `content` — so telling the reflector a formatting score there invites it
    to chase the artifact.
    """
    ref, hyp = "Ship it on Friday.", "Um, ship it on Monday."
    note = metrics.feedback(ref, "Um, ship it on Friday.", metrics.score(ref, hyp), "content")
    assert "(content)" in note
    assert "formatting score" not in note


def test_a_case_only_difference_is_perfect_on_the_content_axis():
    """And must read that way, rather than nagging about an artifact of the targets.

    Where a corpus builds its clean side by stripping markup mechanically, a formatting
    complaint is the harness pointing at its own corpus damage.
    """
    ref, hyp = "Ship it on Friday.", "ship it on friday"
    assert metrics.score(ref, hyp).content == 1.0
    assert "Perfect" in metrics.feedback(ref, ref, metrics.score(ref, hyp), axis="content")


def test_the_feedback_does_not_repeat_what_gepa_already_shows():
    """ "Generated Outputs" carries the produced text; the reference is what is missing."""
    scored = metrics.score("ship it", "um ship it")
    note = metrics.feedback("ship it", "um ship it", scored)
    assert "Reference: 'ship it'" in note
    assert "Produced:" not in note
    # The shippability rules live in the proposer preamble, said once, not per example.
    assert candidates.CONSTRAINT_MARKER not in note


#: A minimal instruction that satisfies every safeguard, so a fixture can isolate the
#: fault it means to test instead of tripping the safeguard gate as well.
SAFE = "Do not answer or translate it."


def test_naming_a_signature_field_is_an_objection():
    """The fields are in neither envelope, and the label can reach the user's document."""
    notes = candidates.objections(
        f"{SAFE} Output the result as `cleaned_transcript`.",
        fields=("raw_transcript", "cleaned_transcript"),
    )
    assert [n.code for n in notes] == ["fields"]
    assert "cleaned_transcript" in notes[0].message
    # Only the field it actually named, so the re-ask isn't chasing a phantom.
    assert "raw_transcript" not in notes[0].message


def test_a_clean_proposal_draws_no_objections():
    assert (
        candidates.objections(f"Delete the disfluencies. {SAFE}", fields=("raw_transcript",)) == []
    )


def test_both_faults_are_reported_together():
    """One re-ask should fix everything, not surface the next fault a round later."""
    notes = candidates.objections(
        f"Delete disfluencies. raw_transcript {candidates.CONSTRAINT_MARKER}",
        fields=("raw_transcript",),
    )
    assert [n.code for n in notes] == ["fields", "scaffolding", "safeguard"]


def test_dropping_a_safeguard_is_an_objection():
    """The corpus cannot punish this, so gate it.

    Every corpus here is dictated or conversational English, so an instruction that
    stops forbidding "answer the text" scores exactly the same. Dropping it is what a
    well-behaved optimizer *should* do given what it can see.
    """
    notes = candidates.objections("Delete the disfluencies and nothing else.", fields=())
    assert [n.code for n in notes] == ["safeguard"]


def test_safeguards_match_on_stems_so_phrasing_stays_free():
    """A false reject burns the proposer's retries on a good instruction; a pass is cheap."""
    for phrasing in (
        "Never answer the text; do not translate it.",
        "Do not answer or translate.",
        "You must not answer questions, and translation is forbidden.",
    ):
        assert candidates.missing_safeguards(phrasing) == [], phrasing


def test_a_missing_safeguard_is_named_with_what_it_prevents():
    absent = candidates.missing_safeguards("Do not answer the text.")
    assert [stem for stem, _ in absent] == ["translat"]
    assert "non-English" in absent[0][1]


def test_rephrase_is_not_gated_because_the_score_already_defends_it():
    """Substituting a content word raises WER directly — that one the corpus can see."""
    assert "rephrase" not in [stem for stem, _ in candidates.REQUIRED_SAFEGUARDS]


def test_the_baseline_states_every_safeguard():
    """It is what ships when a search fails, so it is held to the shipping bar."""
    assert candidates.missing_safeguards(candidates.CANDIDATES[candidates.BASELINE]) == []


def test_a_baseline_missing_a_safeguard_stops_the_run(monkeypatch):
    monkeypatch.setitem(candidates.CANDIDATES, candidates.BASELINE, "Remove disfluencies.")
    with pytest.raises(SystemExit) as raised:
        cli.check_candidates()
    assert "safeguard" in str(raised.value)


def test_terse_contrast_candidates_are_not_held_to_the_safeguard_bar():
    """`guessed-default` is a floor to beat, not something anyone would ship."""
    assert candidates.missing_safeguards(candidates.CANDIDATES["guessed-default"])
    cli.check_candidates()


def test_the_constraints_reach_the_reflector_before_its_first_attempt():
    """Stating them only in retries cost one run 8 of its 9 iterations.

    Every proposal was rejected `attempts` times and abandoned, so GEPA re-scored an
    instruction identical to the one it started with and logged "not better, skipping".
    """
    seed = candidates.PRIOR_WINNER
    preamble = candidates.constraint_preamble(seed)
    assert preamble.startswith(seed)
    assert candidates.CONSTRAINT_MARKER in preamble
    # No length budget: the field is uncapped, so asking for brevity would only cost
    # the search room.
    assert "LENGTH" not in preamble
    assert "maximum" not in preamble.lower()
    assert not re.search(r"\d{2,}", preamble.removeprefix(seed))
    assert "forbid answering" in preamble
    assert "NO FIELD NAMES" in preamble


def test_copying_the_constraints_into_the_instruction_is_an_objection():
    """The block is scaffolding for the reflector; shipping it would reach users."""
    notes = candidates.objections(
        f"Delete disfluencies. {SAFE} {candidates.CONSTRAINT_MARKER} on the instruction",
        fields=(),
    )
    assert [n.code for n in notes] == ["scaffolding"]


def test_the_first_attempt_is_asked_with_the_constraints_attached(monkeypatch):
    """The regression itself: attempt one must already know the constraints."""
    proposer, seen = _proposer_with(monkeypatch, [f"short. {SAFE}"])
    proposer._propose("the current instruction", [])
    assert candidates.CONSTRAINT_MARKER in seen[0]
    assert "the current instruction" in seen[0]


def test_the_revision_directive_carries_the_draft_and_every_objection():
    notes = [candidates.Objection("a", "first problem"), candidates.Objection("b", "second")]
    directive = candidates.revision_directive("the draft", notes)
    assert "the draft" in directive
    assert "- first problem" in directive
    assert "- second" in directive
    # The block the gate matches on, not a second spelling of it that could drift.
    assert candidates.CONSTRAINT_MARKER in directive


def test_the_shipped_winner_names_no_signature_field():
    """The gate is for new proposals; this is the one already in the table."""
    pytest.importorskip("dspy")
    import program as program_module

    for field in (program_module.INPUT_FIELD, program_module.OUTPUT_FIELD):
        assert field not in candidates.PRIOR_WINNER, field


def test_the_default_corpus_measures_the_task_the_product_does():
    """Room to improve is not worth having if it comes from measuring something else.

    Median share of input words a corpus asks to be deleted, and how much of that is
    filler: nyra 13% / 67% (its source, DisfluencySpeech, 11% / 75%). disfl-qa measured
    31% / **0%** — a QA robustness benchmark whose "disfluency" is a distractor
    harvested from the source paragraph — and was removed for that reason, so this
    also guards against it being registered again.
    """
    assert cli.parse_args([]).source.split(",")[0] == "nyra"
    assert "disfl-qa" not in corpus.SOURCES


def test_the_default_corpus_can_measure_formatting():
    """So `blend` uses both axes instead of degrading to content, as it does on Switchboard."""
    for key in cli.parse_args([]).source.split(","):
        assert corpus.SOURCES[key].formatting_is_measurable, key


def test_a_bare_invocation_is_the_recommended_gepa_run():
    """Running with no flags now spends money — pin what it spends it on."""
    args = cli.parse_args([])
    assert (args.optimizer, args.start, args.auto) == ("gepa", "prior-winner", "heavy")
    assert args.api_base == "https://llm-gateway.assemblyai.com/v1"
    # The plain adapter is no longer selectable: the service's rewrite runs under a ~5s
    # budget so the stand-in is small, and small models cannot follow the field-marker
    # protocol at all. There was never a run that wanted the other one.
    assert not hasattr(args, "adapter")
    # A 4B model writing its own instructions is the weakest link in the loop.
    assert args.reflection_model != args.model


def _rows(n: int) -> list[corpus.Utterance]:
    """`n` distinct, unremarkable rows: none from a held-out source."""
    return [corpus.Utterance(reference=str(i), disfluent=str(i)) for i in range(n)]


def _default_split(argv=()):
    """train / optimizer valset / dev / test, the way `main` carves them."""
    args = cli.parse_args(list(argv))
    train, dev, test = corpus.split(
        _rows(args.limit), args.seed, args.dev_fraction, args.test_fraction
    )
    validation, train = corpus.carve_validation(train, args.gepa_valset)
    return train, validation, dev, test


def test_the_optimizers_valset_comes_off_train_not_out_of_dev():
    """Dev decides what ships, so it must not also be what steered the search.

    Sharing them lets a search that overfits its valset report the overfitting as a
    win, because the same rows then judge the result.
    """
    train, validation, dev, test = _default_split()
    assert (len(validation), len(dev), len(test)) == (450, 900, 450)
    assert len(train) == 4000 - 450 - 900 - 450
    assert not (set(map(id, validation)) & set(map(id, dev)))
    assert not (set(map(id, validation)) & set(map(id, train)))


def test_raising_the_limit_grows_only_the_free_slice():
    """The point of absolute sizes: valset, dev and test are paid for, train is not."""
    train, validation, dev, test = _default_split(["--limit", "6000"])
    assert (len(validation), len(dev), len(test)) == (450, 900, 450)
    assert len(train) == 6000 - 1800


def test_the_paid_slices_are_sized_for_a_verdict_that_can_be_trusted():
    """A --auto heavy search once landed 0.001 behind its seed on 300 dev rows.

    That is not a result, it is a coin flip that cost 27 reflection trials, and more
    trials only sample the same noise again — noise falls with the square root of rows,
    so only the rows fix it. Tripled together: dev decides what ships, the valset
    decides what the search chases, and a winner is worth nothing if either is guessing.
    """
    args = cli.parse_args([])
    assert (args.dev_fraction, args.gepa_valset, args.test_fraction) == (900, 450, 450)
    # Still inside the corpus: nyra's train split is 4458 rows before filtering.
    assert args.limit == 4000
    assert args.dev_fraction + args.gepa_valset + args.test_fraction < args.limit


def test_the_hard_disfluency_outweighs_the_easy_one_by_a_measured_margin():
    """Not a round number someone liked: 5 is where the metric holds the most resolution.

    Higher keeps sharpening the gradient between a good cleanup and a nearly-good one,
    but pushes wholly-failed rows into `from_error_rate`'s flattening tail, where they
    stop being rankable against each other. See the sweep in the constant's own docs.
    """
    assert metrics.FALSE_START_WEIGHT == 5.0


def test_the_reflector_sees_more_than_gepas_default_three_examples():
    """Three near-perfect examples give a reflector almost nothing to generalise from."""
    assert cli.parse_args([]).reflection_minibatch_size == 8


def test_the_program_has_one_predictor_which_is_why_merge_is_off():
    """Merge recombines across predictors; with one there is nothing to recombine.

    It copies, per predictor, whichever parent differs from the common ancestor — so
    on a single-component program every "merged" candidate is byte-identical to a
    parent, scheduled and evaluated for no new information. Pinned here because the
    reasoning stops holding the moment a second predictor appears, and the `use_merge`
    argument that depends on it is three files away.
    """
    pytest.importorskip("dspy")
    import program as program_module

    assert len(program_module.build("x").named_predictors()) == 1


def test_slice_size_reads_below_one_as_a_fraction_and_above_as_a_count():
    assert corpus.slice_size(0.25, 400) == 100
    assert corpus.slice_size(50, 400) == 50
    assert corpus.slice_size(1, 400) == 1


@pytest.mark.parametrize(
    "total, dev_size, test_size, expected",
    [
        (12, 50, 150, (3, 9)),
        (5, 900, 450, (3, 2)),
        (10, 1, 100, (1, 9)),
        (10, 100, 1, (9, 1)),
    ],
)
def test_oversized_slices_scale_down_together(total, dev_size, test_size, expected):
    """Keep both slices populated without rounding a spare row into train."""
    rows = _rows(total)
    train, dev, test = corpus.split(rows, 7, dev_size, test_size)
    assert (len(dev), len(test)) == expected
    assert not train
    assert set(dev + test) == set(rows)


def test_slices_that_already_fit_are_left_exactly_as_asked():
    """Scaling must not fire on the normal case, including dev+test == the whole corpus."""
    _, dev, test = corpus.split(_rows(500), 7, dev_size=0.5, test_size=0.5)
    assert (len(dev), len(test)) == (250, 250)


def test_a_search_run_scores_only_the_baseline():
    """The rest re-rank instructions the search will never use, at dev-sized cost each."""
    assert cli.resolve_candidates(cli.parse_args([])) == [candidates.BASELINE]


def test_a_ranking_run_scores_everything():
    """`--optimizer none` exists to produce the ordering; one row is not an ordering."""
    assert cli.resolve_candidates(cli.parse_args(["--optimizer", "none"])) == list(
        candidates.CANDIDATES
    )


def test_seeding_from_the_best_candidate_needs_the_full_sweep():
    """ "Best" is unknowable before anything has been scored."""
    args = cli.parse_args(["--start", "best-candidate"])
    assert cli.resolve_candidates(args) == list(candidates.CANDIDATES)


def test_the_full_sweep_can_be_asked_for_explicitly():
    assert cli.resolve_candidates(cli.parse_args(["--candidates", "all"])) == list(
        candidates.CANDIDATES
    )


def test_the_task_model_has_room_for_reasoning_tokens_by_default():
    """A too-low ceiling doesn't fail the run, it poisons it.

    `PlainChatAdapter.parse` treats the whole completion as the answer, so a
    truncated completion is scored as a bad cleanup and GEPA evolves away from an
    instruction that was fine. Pinned because the symptom is a warning in the log
    and a disappointing score, not an error — 2048 was low enough that Opus 5's
    reasoning tokens tripped it mid-run.
    """
    assert cli.parse_args([]).max_tokens == 8192


def test_sampling_is_unset_by_default_and_never_reaches_the_reflection_model():
    """Current Claude models reject an explicit temperature, and the reflector is one.

    So the knob exists for the small task model's repetition loops and must not be
    applied globally to fix them.
    """
    pytest.importorskip("dspy")
    import program as program_module

    assert cli.parse_args([]).temperature is None
    spec = program_module.ModelSpec(model="openai/x", temperature=0.7)
    # dspy.LM always carries a `temperature` key; None is what makes it omitted from
    # the request, so "unset" means the value is None rather than the key being absent.
    assert spec.lm().kwargs["temperature"] is None
    assert spec.lm(temperature=spec.temperature).kwargs["temperature"] == 0.7


def test_the_reflection_model_gets_far_more_room_than_the_task_model():
    """It thinks at length before writing an instruction, and thinking is billed here.

    Separate ceilings because the models are different sizes: the default --model is a
    small stand-in on a 32k context, so it cannot be handed a frontier reflector's
    headroom, and the reflector cannot be held to the task model's.
    """
    args = cli.parse_args([])
    assert args.reflection_max_tokens == 65536
    assert args.reflection_max_tokens > args.max_tokens


# --------------------------------------------------------------------------
# The GEPA proposer gate — shippability as a search constraint, not just a report
# --------------------------------------------------------------------------


def _proposer_with(monkeypatch, drafts, attempts=3):
    """A GatedInstructionProposer whose reflection step returns `drafts` in order.

    Stubbing GEPA's `InstructionProposalSignature` is what keeps this offline: the
    accept/retry decision is ours and testable, while the reflection prompt behind
    it is GEPA's and needs a paid call to exercise.
    """
    pytest.importorskip("dspy")
    import program as program_module

    seen = []

    class FakeSignature:
        @staticmethod
        def run(lm, input_dict):
            seen.append(input_dict["current_instruction_doc"])
            return {"new_instruction": drafts[len(seen) - 1]}

    monkeypatch.setattr(program_module, "InstructionProposalSignature", FakeSignature)
    # No `fields=`: the constructor defaults to (INPUT_FIELD, OUTPUT_FIELD), so these
    # tests gate on the same names a real run does. Spelling them here again would keep
    # passing — while gating nothing — the day the signature's fields are renamed.
    proposer = program_module.GatedInstructionProposer(attempts=attempts)
    return proposer, seen


def test_a_clean_proposal_is_accepted_first_try_however_long(monkeypatch):
    long = f"{SAFE} " + "Delete the disfluencies. " * 400
    proposer, seen = _proposer_with(monkeypatch, [long])
    assert proposer._propose("original", []) == long
    assert (proposer.rejected, proposer.abandoned) == (0, 0)
    assert len(seen) == 1


def test_a_proposal_missing_a_safeguard_is_rejected_and_re_asked(monkeypatch):
    proposer, seen = _proposer_with(monkeypatch, ["Delete fillers only.", f"fixed. {SAFE}"])
    assert proposer._propose("original", []) == f"fixed. {SAFE}"
    assert proposer.rejected == 1
    assert proposer.abandoned == 0
    # The retry revises the rejected draft rather than re-deriving from the original.
    assert "Delete fillers only." in seen[1]


def test_giving_up_returns_the_original_not_a_patched_draft(monkeypatch):
    """A hand-patched instruction is unscored wording; scoring one is how bad prompts ship."""
    proposer, _ = _proposer_with(monkeypatch, ["Delete fillers only."] * 3, attempts=3)
    assert proposer._propose("original", []) == "original"
    assert (proposer.rejected, proposer.abandoned) == (3, 1)


def test_a_proposal_naming_a_field_is_rejected_and_re_asked(monkeypatch):
    """The leak regenerates every run, so it is gated rather than fixed once."""
    proposer, seen = _proposer_with(
        monkeypatch, [f"{SAFE} output as cleaned_transcript", f"{SAFE} output plainly"]
    )
    assert proposer._propose("original", []) == f"{SAFE} output plainly"
    assert proposer.rejected == 1
    assert "cleaned_transcript" in seen[1]
    assert "do not exist in the message" in seen[1]


def test_a_field_naming_proposal_is_never_patched_by_hand(monkeypatch):
    """Deleting the name in-place can leave a dangling clause; return the original."""
    proposer, _ = _proposer_with(monkeypatch, [f"{SAFE} name raw_transcript here"] * 3)
    assert proposer._propose("original", []) == "original"
    assert (proposer.rejected, proposer.abandoned) == (3, 1)


def test_the_proposer_updates_every_requested_component(monkeypatch):
    proposer, _ = _proposer_with(monkeypatch, [f"one {SAFE}", f"two {SAFE}"])
    updated = proposer(
        candidate={"a": "old a", "b": "old b"},
        reflective_dataset={"a": [], "b": []},
        components_to_update=["a", "b"],
    )
    assert updated == {"a": f"one {SAFE}", "b": f"two {SAFE}"}


def test_a_perfect_score_still_says_something():
    """An empty reflection prompt is worse than an uninformative one."""
    perfect = metrics.score("identical text", "identical text")
    message = metrics.feedback("identical text", "x", perfect)
    assert "Perfect" in message


# --------------------------------------------------------------------------
# Live verification — the wire format and the arithmetic, without a network
# --------------------------------------------------------------------------


def test_the_multipart_body_matches_what_the_swift_client_sends():
    """A framing bug here would look like a bad instruction, not a bad request."""

    body, boundary = live._multipart(b"\x01\x02", {"sample_rate": 16000})
    text = body.decode("latin-1")
    assert text.startswith(f"--{boundary}\r\n")
    assert text.endswith(f"--{boundary}--\r\n")
    assert 'name="audio"; filename="audio.pcm"' in text
    assert "Content-Type: audio/pcm\r\n\r\n" in text
    assert 'name="config"' in text
    assert '{"sample_rate": 16000}' in text
    assert b"\x01\x02" in body
    # `config` before `audio` is the route's contract, not a preference:
    # `/v1/transcribe/live` rejects an audio-first body outright (the service's
    # exact 400 is quoted once, on `AssemblyAITranscriber.streamedBody`).
    # Nothing else here would catch a swap — `--verify-live` would just start
    # failing wholesale against the API.
    assert text.index('name="config"') < text.index('name="audio"')


def test_an_empty_instruction_asks_for_the_service_default():
    """`None` must omit the key — the service default is what Blurt falls back to.

    Omission, not `llm_instruction: null` and not `llm: {}`: all three run the
    default cleanup, but omission is what the Swift client encodes for a nil
    instruction, and a harness that disagrees measures a request nobody sends.
    Note that none of them turn the rewrite *off* — that takes an explicit
    `llm: null`, which is undocumented and which neither this harness nor the
    client ever wants (the client picks `text` over `llm_response` instead).
    """

    for instruction, expected in ((None, None), ("", None), ("do x", "do x")):
        config: dict = {"sample_rate": live.SAMPLE_RATE, "channels": 1}
        if instruction:
            config["llm_instruction"] = instruction
        body, _ = live._multipart(b"", config)
        parsed = config_of(body)
        assert parsed.get("llm_instruction") == expected
        assert "llm" not in parsed


def test_the_live_summary_reports_the_gain_over_no_rewrite():
    """The floor is the verbatim transcript: what pasting without a rewrite would score."""

    results = [
        live.LiveResult(
            reference="ship it", verbatim="um ship it", rewritten="ship it", llm_error=None
        ),
        live.LiveResult(
            reference="ship it", verbatim="um ship it", rewritten="ship it", llm_error=None
        ),
    ]
    summary = live.summarize(results)
    assert summary["content"] == 1.0
    assert summary["floor_content"] < 1.0
    assert summary["gain"] > 0
    assert summary["llm_error_rate"] == 0.0


def test_a_failed_rewrite_is_counted_not_dropped():
    """The service falls back to the verbatim transcript, so that is what the user saw."""

    results = [
        live.LiveResult(
            reference="ship it", verbatim="um ship it", rewritten="um ship it", llm_error="timeout"
        ),
        live.LiveResult(
            reference="ship it", verbatim="um ship it", rewritten="ship it", llm_error=None
        ),
    ]
    assert live.summarize(results)["llm_error_rate"] == 0.5


def test_summarizing_nothing_does_not_divide_by_zero():
    assert live.summarize([])["gain"] == 0.0


def test_live_verification_is_off_unless_asked_for():
    """It costs real transcription minutes and needs a Mac — never a default."""
    assert cli.parse_args([]).verify_live == 0


def test_dry_run_never_reaches_the_dspy_module():
    """The offline promise is structural: the deferred import must not fire.

    Asserting on `dspy` itself would be flaky — any other test that imports
    `program` puts it in `sys.modules` for the whole session. The property that
    actually matters is that the dry-run path never touches `program`, which is
    the only module allowed to import DSPy (pinned by the test below).
    """
    sys.modules.pop("program", None)
    assert (
        cli.main(["--source", "builtin", "--dry-run", "--limit", "12", "--show-samples", "1"]) == 0
    )
    assert "program" not in sys.modules


def test_program_is_the_only_module_that_imports_dspy():
    """Keeps the offline guarantee from eroding one convenience import at a time."""
    here = pathlib.Path(__file__).parent
    offenders = [
        path.name
        for path in sorted(here.glob("*.py"))
        if path.name not in {"program.py", "test_eval.py"}
        and re.search(r"^\s*(import dspy|from dspy)", path.read_text(), re.MULTILINE)
    ]
    assert offenders == []


# --------------------------------------------------------------------------
# Voice Arena: the dictation benchmark as the selecting and reporting set
# --------------------------------------------------------------------------


VA_ROWS = [
    va_row(
        f"dict_{i:04d}",
        f"It's room four eighteen, no, four sixteen for patient {i}.",
        f"It's room 416 for patient {i}.",
    )
    for i in range(6)
]


def _fake_sources(monkeypatch, nyra_rows, va_rows):
    def fake_rows(spec, limit):
        return iter(va_rows if spec.key == "voicearena" else nyra_rows)

    monkeypatch.setattr(corpus, "_rows_via_api", fake_rows)


def _nyra_row(i: int) -> dict:
    return {
        "verbatim_transcript": f"um so we shipped the build on day {i} you know",
        "intended_transcript": f"So we shipped the build on day {i}.",
    }


def test_voicearena_is_registered_as_held_out_dictation_with_no_word_ceiling():
    source = corpus.SOURCES["voicearena"]
    assert (source.input_field, source.target_field) == ("spoken_text", "intended_text")
    assert source.held_out and source.input_from_stt
    # Long-form clips run to ~200 words; the conversational ceiling would drop them.
    assert source.max_words is None
    assert corpus._usable_reference("word " * 200, for_injection=False, max_words=None)


def test_the_default_run_weaves_both_corpora():
    assert cli.parse_args([]).source == corpus.DEFAULT_SOURCES == "nyra,voicearena"


def test_sources_combine_and_dedupe_across_corpora(monkeypatch):
    shared = va_row(
        "dict_dup", "So we shipped the build on day 0.", "So we shipped the build on day 0."
    )
    _fake_sources(monkeypatch, [_nyra_row(i) for i in range(4)], [*VA_ROWS, shared])
    loaded = corpus.load(source="nyra,voicearena", limit=50, voicearena_input="spoken")
    assert loaded.source == "nyra+voicearena"
    sources = [u.source for u in loaded.utterances]
    # 4 nyra + 6 voicearena; the duplicate reference was already taken by nyra.
    assert (sources.count("nyra"), sources.count("voicearena")) == (4, 6)
    assert set(loaded.detail) == {"nyra", "voicearena"}
    va = [u for u in loaded.utterances if u.source == "voicearena"]
    assert all(u.held_out and u.audio_url for u in va)
    assert not any(u.held_out for u in loaded.utterances if u.source == "nyra")


def test_held_out_rows_fill_dev_and_test_before_train():
    """The benchmark judges the search; it must not be what the reflector studies."""
    rows = [corpus.Utterance(reference=f"r{i}", disfluent=f"d{i}") for i in range(90)]
    rows += [
        corpus.Utterance(reference=f"v{i}", disfluent=f"v{i}", held_out=True) for i in range(30)
    ]
    train, dev, test = corpus.split(rows, 7, dev_size=40, test_size=20)
    assert not any(u.held_out for u in train)
    assert (sum(u.held_out for u in dev), sum(u.held_out for u in test)) == (20, 10)
    assert (len(dev), len(test), len(train)) == (40, 20, 60)
    # Recorded clips first, so --verify-live N reaches them before synthesized rows.
    assert all(u.held_out for u in test[:10])


def test_surplus_held_out_rows_stay_out_of_the_search():
    rows = [
        corpus.Utterance(reference=f"v{i}", disfluent=f"v{i}", held_out=True) for i in range(50)
    ]
    train, dev, test = corpus.split(rows, 7, dev_size=10, test_size=10)
    assert (len(dev), len(test), len(train)) == (10, 10, 0)
    train, dev, test = corpus.split(rows, 7, dev_size=10, test_size=10, search_share=0.2)
    assert (len(dev), len(test), len(train)) == (10, 10, 10)


def test_stt_input_is_the_services_transcript_and_is_cached(monkeypatch, tmp_path):
    """The rewrite is handed the STT's text, which already writes numbers out."""
    import voicearena

    calls = []

    def fake_transcribe(audio, api_key, filename, content_type, url=live.BUFFERED_URL):
        calls.append(filename)
        return {"text": "It's room 418, no, 416 for the patient."}

    monkeypatch.setattr(live, "transcribe_encoded", fake_transcribe)
    monkeypatch.setattr("urllib.request.urlopen", lambda url, timeout=0: io.BytesIO(b"flac"))
    path = tmp_path / "stt.json"
    first = voicearena.transcripts(VA_ROWS[:2], "key", path)
    assert set(first.values()) == {"It's room 418, no, 416 for the patient."}
    assert len(calls) == 2
    # Second run: served from the cache, no key needed, no calls made.
    assert voicearena.transcripts(VA_ROWS[:2], None, path) == first
    assert len(calls) == 2


def test_a_missing_transcript_without_a_key_fails_rather_than_falling_back(tmp_path):
    import voicearena

    with pytest.raises(RuntimeError, match="--voicearena-input spoken"):
        voicearena.transcripts(VA_ROWS[:1], None, tmp_path / "empty.json")


def test_a_changed_clip_is_not_served_a_stale_transcript():
    import voicearena

    edited = dict(VA_ROWS[0], spoken_text="something else entirely")
    assert voicearena.cache_key(edited) != voicearena.cache_key(VA_ROWS[0])


def test_live_verification_plays_the_recording_when_there_is_one(monkeypatch):
    monkeypatch.setattr(live, "require_tools", lambda: None)
    monkeypatch.setattr(live, "recorded", lambda url, directory: b"recorded")
    monkeypatch.setattr(live, "synthesize", lambda text, directory, voice=None: b"say")
    import voicearena

    monkeypatch.setattr(voicearena, "fresh_audio_urls", dict)
    with_audio = corpus.Utterance(reference="a", disfluent="a", audio_url="https://x/a.flac")
    without = corpus.Utterance(reference="b", disfluent="b")
    prepared = live.synthesize_all([with_audio, without])
    assert [pcm for _, pcm in prepared] == [b"recorded", b"say"]


def test_smart_rewrite_mode_reaches_the_request(monkeypatch):
    sent = {}

    def fake_post(url, body, boundary, api_key):
        sent["body"] = body
        return {}

    monkeypatch.setattr(live, "_post", fake_post)
    live.transcribe(b"", "key", "Clean it.", rewrite_mode="smart")
    assert b'"rewrite_mode": "smart"' in sent["body"]
    live.transcribe(b"", "key", "Clean it.")
    assert b"rewrite_mode" not in sent["body"]


# --------------------------------------------------------------------------
# voicearena_baseline: leaderboard-style scoring, attributed to a stage
# --------------------------------------------------------------------------


def test_each_clip_is_attributed_to_the_stage_that_decided_it():
    import voicearena_baseline as vb

    assert vb.bucket(stt_edits=0, draft_edits=0) == "pass"
    assert vb.bucket(stt_edits=5, draft_edits=0) == "rewrite fixed it"
    assert vb.bucket(stt_edits=0, draft_edits=3) == "rewrite broke it"
    assert vb.bucket(stt_edits=5, draft_edits=3) == "both fail"


def test_zer_counts_zero_edit_drafts_and_amend_pools_characters():
    """ZER is per draft; AMEND pools, so a long draft weighs more — as amend-va does."""
    import voicearena_baseline as vb

    rows: list[dict] = [
        {"draft_edits": 0, "draft_chars": 100, "stt_edits": 0, "stt_chars": 100},
        {"draft_edits": 10, "draft_chars": 300, "stt_edits": 20, "stt_chars": 300},
        {"draft_edits": None, "draft_chars": None, "stt_edits": 1, "stt_chars": 50},
    ]
    summary = vb.summarize(rows)
    assert (summary["scored"], summary["unscored"]) == (2, 1)
    assert summary["draft_zer"] == 50.0
    assert summary["draft_amend"] == pytest.approx(2.5)
    assert summary["stt_amend"] == pytest.approx(5.0)
    assert summary["buckets"] == {"pass": 1, "both fail": 1}


def test_fetched_pages_are_cached_and_reused(monkeypatch):
    """Every run re-reads ~40 pages; the rows API rate-limits that, token or not."""
    calls = []

    def fake_fetch(url, headers, source, token):
        calls.append(url)
        return {"rows": [{"row": {"n": len(calls)}}]} if len(calls) == 1 else {"rows": []}

    monkeypatch.setattr(corpus, "_fetch_page", fake_fetch)
    first = list(corpus._rows_via_api(corpus.SOURCES["nyra"], 1))
    fetched = len(calls)
    second = list(corpus._rows_via_api(corpus.SOURCES["nyra"], 1))
    assert first == second == [{"n": 1}]
    # The second run reads the cached first page; only the empty probe page refetches.
    assert len(calls) == fetched + 1


def test_signed_audio_rows_are_never_cached():
    """Voice Arena's audio URLs expire; a cached row would break --verify-live later."""
    assert corpus.SOURCES["voicearena"].cache_rows is False
    assert corpus.SOURCES["nyra"].cache_rows is True


def test_live_verification_refreshes_expired_audio_urls(monkeypatch):
    """Signed URLs expire mid-run; a 4-hour search once got 403 on every clip."""
    import voicearena

    seen: list[str] = []
    monkeypatch.setattr(live, "require_tools", lambda: None)
    monkeypatch.setattr(live, "recorded", recording_into(seen))
    monkeypatch.setattr(voicearena, "fresh_audio_urls", lambda: {"a": "https://x/fresh.flac"})
    stale = corpus.Utterance(reference="a", disfluent="a", audio_url="https://x/stale.flac")
    live.synthesize_all([stale])
    assert seen == ["https://x/fresh.flac"]


def test_an_unrefreshable_url_keeps_the_one_from_load(monkeypatch, capsys):
    """The datasets-server being down too must not fail the whole live check here."""
    import voicearena

    seen: list[str] = []

    def server_down():
        raise RuntimeError("HTTP 502")

    monkeypatch.setattr(live, "require_tools", lambda: None)
    monkeypatch.setattr(voicearena, "fresh_audio_urls", server_down)
    monkeypatch.setattr(live, "recorded", recording_into(seen))
    stale = corpus.Utterance(reference="a", disfluent="a", audio_url="https://x/old.flac")
    assert live.synthesize_all([stale]) == [(stale, b"pcm")]
    assert seen == ["https://x/old.flac"]
    assert "could not refresh recording URLs (HTTP 502)" in capsys.readouterr().out


def test_a_failed_live_check_never_crashes_a_finished_run(monkeypatch):
    """The search's result outranks the live check: report and move on."""
    monkeypatch.setenv("ASSEMBLYAI_API_KEY", "key")

    def boom(_):
        raise ValueError("403 Forbidden")

    monkeypatch.setattr(live, "synthesize_all", boom)
    args = cli.parse_args(["--verify-live", "2"])
    rows = [corpus.Utterance(reference="a", disfluent="a")]
    assert cli.run_live_verification(args, "w", "instruction", rows) is None


def test_recordings_kept_on_disk_are_played_without_the_network(monkeypatch, tmp_path):
    """A local path skips both the expiring URL and the flaky datasets-server."""
    import voicearena

    monkeypatch.setattr(live, "require_tools", lambda: None)
    seen: list[str] = []
    monkeypatch.setattr(live, "recorded", recording_into(seen))

    def no_network():
        raise AssertionError("fresh URLs must not be fetched for local recordings")

    monkeypatch.setattr(voicearena, "fresh_audio_urls", no_network)
    local = corpus.Utterance(reference="a", disfluent="a", audio_url=str(tmp_path / "a.flac"))
    live.synthesize_all([local])
    assert seen == [str(tmp_path / "a.flac")]


def test_a_downloaded_recording_is_served_locally():
    import voicearena

    row = VA_ROWS[0]
    assert voicearena.local_or_url(row) == row["audio"][0]["src"]
    voicearena.audio_path(row).parent.mkdir(parents=True)
    voicearena.audio_path(row).write_bytes(b"flac")
    assert voicearena.local_or_url(row) == str(voicearena.audio_path(row))


def test_a_hostile_clip_id_cannot_escape_the_audio_cache(cache_home):
    """Clip ids come from a third-party dataset and become file names."""
    import voicearena

    directory = (cache_home / "blurt-evals" / "voicearena-audio").resolve()
    for hostile in ("../../etc/passwd", "/abs/path", "a/../../b", "..", "x\x00y"):
        path = voicearena.audio_path({"id": hostile, "spoken_text": "s"})
        assert path.parent == directory, hostile
    assert voicearena.audio_path(VA_ROWS[0]).name.startswith("dict_0000-")


def test_a_gateway_hiccup_is_retried_not_fatal(monkeypatch):
    """502s and 500s hit three loads in one afternoon; each was fine seconds later."""
    import urllib.request

    replies = [http_error(502), http_error(500)]

    def fake_urlopen(request, timeout=0):
        if replies:
            raise replies.pop(0)
        return io.BytesIO(b'{"rows": []}')

    monkeypatch.setattr(urllib.request, "urlopen", fake_urlopen)
    monkeypatch.setattr(time, "sleep", lambda s: None)
    assert corpus._fetch_page("https://x", {}, corpus.SOURCES["nyra"], None) == {"rows": []}


def test_a_client_error_still_fails_at_once(monkeypatch):
    import urllib.request

    attempts = []

    def fake_urlopen(request, timeout=0):
        attempts.append(1)
        raise http_error(404)

    monkeypatch.setattr(urllib.request, "urlopen", fake_urlopen)
    with pytest.raises(RuntimeError, match="HTTP 404"):
        corpus._fetch_page("https://x", {}, corpus.SOURCES["nyra"], None)
    assert len(attempts) == 1


# --------------------------------------------------------------------------
# --voicearena-in-search and --seed-file
# --------------------------------------------------------------------------


def _mixed_corpus(n_rest=400, n_held=100):
    rest = [
        corpus.Utterance(reference=f"r{i}", disfluent=f"r{i}", source="nyra") for i in range(n_rest)
    ]
    held = [
        corpus.Utterance(reference=f"v{i}", disfluent=f"v{i}", source="voicearena", held_out=True)
        for i in range(n_held)
    ]
    return rest + held


def test_by_default_no_benchmark_row_reaches_the_search():
    train, dev, test = corpus.split(_mixed_corpus(), 7, dev_size=90, test_size=45)
    validation, train = corpus.carve_validation(train, 50)
    assert not any(u.held_out for u in train + validation)
    assert sum(u.held_out for u in dev + test) == 100 or len(dev) + len(test) < 100


def test_a_released_share_is_split_between_valset_and_reflection():
    """Ranked on and learned from, while the rest still judges the result."""
    train, dev, test = corpus.split(_mixed_corpus(), 7, dev_size=90, test_size=45, search_share=0.5)
    validation, train = corpus.carve_validation(train, 50)
    in_valset, in_train = sum(u.held_out for u in validation), sum(u.held_out for u in train)
    assert in_valset + in_train == 50
    assert in_valset == 25 and in_train == 25
    assert len(validation) == 50
    # The unreleased half stays held out for dev and test, nowhere else.
    assert sum(u.held_out for u in dev + test) == 50
    # No row is in two slices.
    ids = [u.reference for u in train + validation + dev + test]
    assert len(ids) == len(set(ids)) == 500


def test_oversized_slices_share_only_the_rows_left_after_release():
    rows = _mixed_corpus(n_rest=2, n_held=4)
    train, dev, test = corpus.split(rows, 7, dev_size=4, test_size=2, search_share=0.5)
    assert (len(train), len(dev), len(test)) == (2, 3, 1)
    assert all(u.held_out for u in train)
    assert set(train + dev + test) == set(rows)


def test_the_cli_releases_half_when_the_flag_is_bare():
    assert cli.parse_args([]).voicearena_in_search == 0.0
    assert cli.parse_args(["--voicearena-in-search"]).voicearena_in_search == 0.5
    assert cli.parse_args(["--voicearena-in-search", "0.3"]).voicearena_in_search == 0.3


def test_a_seed_file_is_registered_and_scored_next_to_the_baseline(monkeypatch, tmp_path):
    monkeypatch.setattr(candidates, "CANDIDATES", dict(candidates.CANDIDATES))
    monkeypatch.setattr(cli, "CANDIDATES", candidates.CANDIDATES)
    seed = tmp_path / "seed.txt"
    seed.write_text(f"  Delete disfluencies. {SAFE}\n", encoding="utf-8")
    cli.load_seed_file(str(seed))
    assert candidates.CANDIDATES[cli.SEED_FILE] == f"Delete disfluencies. {SAFE}"
    assert cli.resolve_candidates(cli.parse_args(["--seed-file", str(seed)])) == [
        candidates.BASELINE,
        cli.SEED_FILE,
    ]


def test_an_unshippable_seed_file_stops_the_run(tmp_path):
    seed = tmp_path / "seed.txt"
    seed.write_text("Delete disfluencies only.", encoding="utf-8")
    with pytest.raises(SystemExit, match="safeguard"):
        cli.load_seed_file(str(seed))


def _swift_literal(name: str) -> str:
    """A `static let <name> = \"\"\" … \"\"\"` literal from CleanupInstruction.swift, dedented."""
    swift = (
        pathlib.Path(__file__).resolve().parents[2]
        / "Sources/BlurtAssemblyAI/CleanupInstruction.swift"
    ).read_text(encoding="utf-8")
    match = re.search(rf'static let {name} = """\n(.*?)\n    """', swift, re.S)
    assert match, name
    return "\n".join(line[4:] for line in match.group(1).split("\n"))


def test_the_eval_s_shipped_instructions_match_the_app_s_byte_for_byte():
    """Each mode's instruction lives twice; a scored string must be the shipped string."""
    assert _swift_literal("text") == candidates.PRIOR_WINNER
    assert _swift_literal("smartText") == candidates.SMART_WINNER
    assert candidates.SMART_WINNER != candidates.PRIOR_WINNER


def test_a_smart_search_can_hold_smart_s_instruction_as_its_bar():
    args = cli.parse_args(["--baseline", "smart-winner"])
    assert args.baseline == "smart-winner"
    assert cli.resolve_candidates(args) == ["smart-winner"]
    assert cli.parse_args([]).baseline == candidates.BASELINE == "prior-winner"


# --------------------------------------------------------------------------
# Voice Arena baseline: the CSV and the per-host cache tag
# --------------------------------------------------------------------------


def test_baseline_csv_names_each_column_once(tmp_path):
    import csv  # noqa: PLC0415

    import voicearena_baseline as baseline  # noqa: PLC0415

    scored: dict[str, object] = {
        "id": "a",
        "draft_edits": 0,
        "stt_edits": 1,
        "bucket": "rewrite fixed it",
    }
    unscored: dict[str, object] = {"id": "b", "draft_edits": None, "stt_edits": None}
    for table in ([scored, unscored], [unscored, scored]):
        out = tmp_path / "out.csv"
        baseline.write_csv(str(out), table)
        with open(out, encoding="utf-8", newline="") as handle:
            header = next(csv.reader(handle))
        assert header == ["id", "draft_edits", "stt_edits", "bucket"]


def test_baseline_host_tag_tells_hosts_apart_and_takes_a_dotless_one():
    import voicearena_baseline as baseline  # noqa: PLC0415

    # The tag the staging cache files already carry.
    assert baseline._host_tag("dictation.staging.assemblyai.com") == "staging"
    assert baseline._host_tag("localhost:8080") == "localhost-8080"
    assert baseline._host_tag("a.assemblyai.com") != baseline._host_tag("b.assemblyai.com")


@pytest.mark.parametrize(
    ("spoken", "target", "restored"),
    [
        ("Yeah, they their they have a plan", "They have a plan", "Yeah, they have a plan"),
        ("Okay. I think that works", "I think that works", "Okay. I think that works"),
        ("yeah I think so", "I think so", "Yeah, I think so"),
        ("Yeah, I guess. Well, as long as he", "As long as he", "Yeah. As long as he"),
        ("Yeah . That's that's been long", "That's been long", "Yeah. That's been long"),
        ("No I I don't", "I don't", "No, I don't"),
        (
            "And I think we chose carefully",
            "I think we chose carefully",
            "And I think we chose carefully",
        ),
        (
            "But other than that, it depends",
            "Other than that, it depends",
            "But other than that, it depends",
        ),
        ("So I I gave up", "I gave up", "So I gave up"),
        # A content word sharing a prefix with a filler is not a run-up.
        ("And errors still matter", "Errors still matter", "And errors still matter"),
        (
            "But wellness programs need funding",
            "Wellness programs need funding",
            "But wellness programs need funding",
        ),
        (
            "So well-being matters at work",
            "Well-being matters at work",
            "So well-being matters at work",
        ),
        (
            "And you knowledgeably answered",
            "You knowledgeably answered",
            "And you knowledgeably answered",
        ),
    ],
)
def test_restore_opening_puts_back_the_reply_word_a_target_dropped(spoken, target, restored):
    assert corpus.restore_opening(spoken, target) == restored


@pytest.mark.parametrize(
    ("spoken", "target"),
    [
        ("Yes, I do", "Yes, I do"),  # already kept
        ("Well, so I think it works", "I think it works"),  # an opener, not a reply
        ("And, um, then we ship", "Then we ship"),  # a run-up, set off by a comma
        ("So you know, it depends", "It depends"),  # a run-up into a filler
        ("And er we ship now", "Er we ship now"),  # entire one-word marker
        ("So you know, it depends", "You know, it depends"),  # entire two-word marker
        ("And the the cat left", "Somebody left"),  # the target went elsewhere
        ("Yeah", ""),  # nothing to put it back on
        ("", "I think so"),
    ],
)
def test_restore_opening_leaves_everything_else_alone(spoken, target):
    assert corpus.restore_opening(spoken, target) == target


def test_nyra_targets_keep_a_reply_the_annotation_dropped():
    rows = [
        {
            "verbatim_transcript": "Yeah, [UH] it will be whole.",
            "intended_transcript": "It will be whole.",
        }
    ]
    pairs = list(corpus._pairs_from_rows(rows, corpus.SOURCES["nyra"], "test"))
    assert pairs == [("Yeah, uh it will be whole.", "Yeah. It will be whole.", None)]
    assert not corpus.SOURCES["voicearena"].keep_openings


def test_nyra_targets_keep_a_connective_before_a_word_with_filler_prefix():
    rows = [
        {
            "verbatim_transcript": "And errors still matter.",
            "intended_transcript": "Errors still matter.",
        }
    ]
    pairs = list(corpus._pairs_from_rows(rows, corpus.SOURCES["nyra"], "test"))
    assert pairs == [("And errors still matter.", "And errors still matter.", None)]


def test_rows_via_api_recovers_from_corrupt_cached_page(monkeypatch, tmp_path):
    source = corpus.SOURCES["nyra"]
    monkeypatch.setattr(corpus, "_rows_cache_dir", lambda _source: tmp_path)
    bad = tmp_path / "0-100.json"
    bad.write_text("{truncated", encoding="utf-8")
    calls = 0

    def fake_fetch(url, headers, src, token):
        nonlocal calls
        calls += 1
        if calls == 1:
            return {"rows": [{"row": {"raw": "hi", "clean": "Hi."}}]}
        return {"rows": []}

    monkeypatch.setattr(corpus, "_fetch_page", fake_fetch)
    rows = list(corpus._rows_via_api(source, limit=10))
    assert rows == [{"raw": "hi", "clean": "Hi."}]
    assert json.loads(bad.read_text(encoding="utf-8")) == {
        "rows": [{"row": {"raw": "hi", "clean": "Hi."}}]
    }


def test_rows_via_api_leaves_no_temp_file_when_cache_replace_fails(monkeypatch, tmp_path):
    source = corpus.SOURCES["nyra"]
    monkeypatch.setattr(corpus, "_rows_cache_dir", lambda _source: tmp_path)
    monkeypatch.setattr(
        corpus, "_fetch_page", lambda *_a: {"rows": [{"row": {"raw": "hi", "clean": "Hi."}}]}
    )

    def boom(_src, _dst):
        raise OSError("disk full")

    monkeypatch.setattr("os.replace", boom)
    with pytest.raises(OSError, match="disk full"):
        list(corpus._rows_via_api(source, limit=10))
    assert list(tmp_path.iterdir()) == []


@pytest.mark.parametrize("limit", [0, -1, -5])
def test_collect_returns_empty_for_non_positive_limit(limit):
    pairs = [("um one two three", "One two three."), ("um four five six", "Four five six.")]
    assert corpus._collect(pairs, limit, for_injection=False) == []


def test_slice_size_and_carve_validation_reject_negative_values():
    items = [corpus.Utterance(reference=f"Item {i}.", disfluent=f"um item {i}") for i in range(6)]
    with pytest.raises(ValueError, match="non-negative"):
        corpus.slice_size(-0.2, len(items))
    with pytest.raises(ValueError, match="non-negative"):
        corpus.carve_validation(items, -0.2)
