# Blurt keyboard English model

The four-layer causal Transformer predicts English a word piece at a time, 256 wide, from
16 pieces of context and up to 16 letters typed of the word in progress. Its 8,192 pieces
(`tokenizer.json`) were learned from the training text below, and its weights started new.
It trains in three stages: educational web text, then SODA, then some of that web text again beside human
conversation from BYU Chit-Chat, PersonaChat, Taskmaster, NUS SMS, Topical-Chat,
Multi-Session Chat and the Blended Skill Talk training split. In half the training words the
model also sees letters, three in ten of those with an error. The errors are counted from
the training fold of the typing study credited below; its text is not trained on. `lexicon.txt` lists the words of
`words.txt` and every word seen at least 20 times in the web text, commonest first; it holds
words and their order only. The [training scripts](../../../../evals/keyboard-usage/training/README.md)
give the recipe.

The preparation step filters common identifiers, masks SODA speakers, excludes
exact normalized matches with the evaluation messages and keyboard prompts,
and never learns a masked name. No Blurt typing history, personal
messages or dictation audio from users of the app enter training.

The following credits cover the weights, the pieces and the word lists.
`words.txt`, `lexicon.txt`, `truecase.txt`, and `KeyboardLanguageTables.swift` also draw on Tatoeba, C4, PhotoChat, `wordfreq`, `pyspellchecker`, Webster's 2nd International (`/usr/share/dict/web2`), AOSP LatinIME, SCOWL, Unicode CLDR, and Universal Dependencies `UD_English-EWT`. Consider the
terms of each source before redistributing derivatives.

## Training sources

- Hugging Face, [SmolLM-Corpus](https://huggingface.co/datasets/HuggingFaceTB/smollm-corpus/tree/3ba9d605774198c5868892d7a8deda78031a781f), 2024, its `fineweb-edu-dedup` part, drawn from Common Crawl. ODC-By 1.0 for the collection. Source pages have their own rights. [Common Crawl terms](https://commoncrawl.org/terms-of-use). Sentences from one million pages.
- Hyunwoo Kim et al., [SODA](https://huggingface.co/datasets/allenai/soda), 2023. CC BY 4.0. English dialogue turns from all three splits, with speaker names replaced.
- Tao Chen and Min-Yen Kan, [National University of Singapore SMS Corpus](https://doi.org/10.25540/WVM0-4RNX), English release of March 9, 2015. CC BY 4.0. [Source archive](https://github.com/kite1988/nus-sms-corpus).
- Bill Byrne et al., [Taskmaster-1](https://github.com/google-research-datasets/Taskmaster/tree/master/TM-1-2019), 2019. CC BY 4.0. User turns from the written training split.
- [Tatoeba](https://tatoeba.org/en/downloads) contributors. English sentences, CC BY 2.0 FR.
- Colin Raffel et al., [C4](https://huggingface.co/datasets/allenai/c4) via AllenAI. Three English training shards, filtered for conversational sentences. ODC-By 1.0 for the collection. Source pages have their own rights. [Common Crawl terms](https://commoncrawl.org/terms-of-use).
- Karthik Gopalakrishnan et al., [Topical-Chat](https://github.com/alexa/Topical-Chat/tree/7c939229cbcf6f55f6977b341a5a2f2fe982d53f), 2019. Training conversations, split into sentences. The repository lists CDLA-Sharing 1.0. Confirm the terms before redistributing derivatives.
- Eric Michael Smith et al., [Blended Skill Talk](https://huggingface.co/datasets/ParlAI/blended_skill_talk/tree/d7b0093243439fa5f0cd9663125cc47575ced2ea), 2020, via ParlAI. Free messages from the training split. The dataset card states no license. Confirm the terms before release.
- Jing Xu, Arthur Szlam and Jason Weston, [Beyond Goldfish Memory: Long-Term Open-Domain Conversation](https://arxiv.org/abs/2107.07567), 2021. Multi-Session Chat, from [a copy on the Hugging Face Hub](https://huggingface.co/datasets/nayohan/multi_session_chat/tree/78b67491c43823fc169cab827ab3f82805e0235b). Dialogue turns only. The dataset card states no license, and the original release's terms have not been confirmed. Confirm the terms before release.
- Saizheng Zhang et al., [Personalizing Dialogue Agents](https://arxiv.org/abs/1801.07243), 2018. [PersonaChat train_none_original](https://huggingface.co/datasets/OmarAbdelbary/persona-chat/tree/0f9f35a1c4705877c5546e4864aba99d3423bcb9). Only the two conversational turns per row were used. Candidate replies were excluded.
- BYU Perception, Control & Cognition Lab, [Chit-Chat Challenge](https://github.com/BYU-PCCL/chitchat-dataset) and [study](https://www.scitepress.org/Papers/2020/89399/89399.pdf). The [repository license](https://github.com/BYU-PCCL/chitchat-dataset/blob/master/LICENSE) lists MIT. Only filtered single messages from training participants are used. Check the scope of the text license before releasing text.
- Xiaoxue Zang, Lijuan Liu, Maria Wang, Yang Song, Hao Zhang and Jindong Chen, [PhotoChat](https://aclanthology.org/2021.acl-long.479/), 2021. [Google Research training files](https://github.com/google-research/google-research/tree/49a903f099d140bc4793760b115ded6cc2845e2b/multimodalchat/photochat/train) under the [repository data terms](https://github.com/google-research/google-research/blob/master/README.md), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Only normalized, filtered text turns were encoded. The pipeline excludes photo events, captions, IDs, URLs and media.
- Robyn Speer, [wordfreq](https://github.com/rspeer/wordfreq) (`en`, `large`), 2022. Code under Apache 2.0, frequency data under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). Used to Zipf-rank and filter `lexicon.txt` and `words.txt`.
- Tyler Barrus, [pyspellchecker](https://github.com/barrust/pyspellchecker) English dictionary, MIT. Used alongside public-domain Webster's 2nd International (`/usr/share/dict/web2`) for orthographic validation of `lexicon.txt` and `words.txt`.
- Android Open Source Project (AOSP) [LatinIME `en_US_wordlist.combined`](https://android.googlesource.com/platform/packages/inputmethods/LatinIME), Apache 2.0. Used by `piece_lists_curate.py` to derive `truecase.txt` and `KeyboardLanguageTables.contractions`.
- Kevin Atkinson, [SCOWL / Hunspell `en_US`](http://wordlist.aspell.net/), MIT/BSD-like license. Used for lowercase vs. proper-noun disambiguation, contraction filtering, and abbreviation filtering.
- Unicode Consortium, [Unicode CLDR `common/segments/en.xml`](https://github.com/unicode-org/cldr), [Unicode-3.0](https://www.unicode.org/license.txt). Used to derive `KeyboardLanguageTables.nonSentenceAbbreviations`.
- Natalia Silveira et al., [Universal Dependencies `UD_English-EWT`](https://github.com/UniversalDependencies/UD_English-EWT), [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). Train split used for mid-sentence case ratios in `truecase.txt`; dev and test splits used strictly for held-out evaluation.
- Andrew R. Golding and Dan Roth, "A Winnow-Based Approach to Context-Sensitive Spelling Correction" (_Machine Learning_, 1999), and Andrew J. Carlson, Jeffrey Rosen, and Dan Roth, "Scaling Up Context-Sensitive Text Correction" (_AAAI/EMNLP_, 2001). Canonical English real-word confusion sets in `KeyboardLanguageTables.confusions`, supplemented by empirical pairs from `typing37k-clean`'s training fold.

## Evaluation and overlap filtering

Katri Leino (2024), [ITE Typing dataset](https://doi.org/10.5281/zenodo.12528163),
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The data preparation uses
the English prompt list to exclude exact matches from next-word training.

Blended Skill Talk’s validation and test splits are used for evaluation and overlap exclusions only. Because its training split now contributes to the model, scores on these splits measure the same kind of conversation. The ITE prompt sentences give a check from a different source.

The earlier model’s evaluation used [REALTALK](https://github.com/danny911kr/REALTALK/tree/48b3ab884a34baf659243d3188df478dd401a70a) and Topical-Chat.

Keith Vertanen and Per Ola Kristensson, [Enron Mobile Email Dataset](https://keithv.com/software/enronmobile/), 2011. Mai Hoang Dao, Catherine Lai and Peter Bell, [MaiChat](https://doi.org/10.7488/ds/8083), 2026, CC BY-SA 4.0. Feanor Labs, [Auri iPhone Keyboard Benchmark 2026](https://github.com/Feanor-Labs/auri-keyboard-benchmark-2026/blob/27dd9106ae6837f60229b2b5f94cc81ae7f536ca/language-corpus.json), CC BY 4.0.
Hannah Rashkin et al., [EmpatheticDialogues](https://huggingface.co/datasets/facebook/empathetic_dialogues), 2019. Only the original test split is used for evaluation. The [Common Voice sentence collection](https://github.com/common-voice/common-voice/blob/b4a397a35f35ec504cbf1e5d1836bd96d571aeac/server/data/en/sentence-collector.txt) and [MASSIVE](https://huggingface.co/datasets/AmazonScience/massive) are used to reproduce historical exclusions from this test set. Neither contributes training examples.

The correction rule's numbers were chosen on a development fold of [typing37k-clean](https://huggingface.co/datasets/MostLime/typing37k-clean), and [makes-sense/keyboard-eval](https://huggingface.co/datasets/makes-sense/keyboard-eval) is used for scoring. Neither contributes training text. Two of the rule's settings were chosen on the Auri benchmark's typing cases, credited above. The typing errors shown in training are counted from typing37k-clean's training fold: which letters people struck for which, and the misspellings they made of a word. Its development and test folds are never read for that. Confirm the terms of each before redistributing them.

The keyboard bundles the trained weights, the pieces and the word lists. It excludes the source corpora. Dataset license labels describe the individual sources. They do not assign a license to this release.
