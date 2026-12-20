# Blurt Next Word English

The model predicts English words following a space. Its trainable parameters were initialized randomly. The training program learns from the next word in each normalized utterance. It strips common identifiers and replaces SODA speaker names. The model and vocabulary are compressed derivatives of training on public text. No user typing history, personal messages or dictations from Blurt are used. Consider the terms for each source before redistributing a model.

## Training sources

- Hyunwoo Kim et al., [SODA](https://huggingface.co/datasets/allenai/soda), 2023. CC BY 4.0. English training dialogue turns with speaker names replaced.
- Tao Chen and Min-Yen Kan, [National University of Singapore SMS Corpus](https://doi.org/10.25540/WVM0-4RNX), English release of March 9, 2015. CC BY 4.0. [Source archive](https://github.com/kite1988/nus-sms-corpus).
- Bill Byrne et al., [Taskmaster-1](https://github.com/google-research-datasets/Taskmaster/tree/master/TM-1-2019), 2019. CC BY 4.0. User turns from the written training split.
- [Tatoeba](https://tatoeba.org/en/downloads) contributors. English sentences, CC BY 2.0 FR.
- Colin Raffel et al., [C4](https://huggingface.co/datasets/allenai/c4) via AllenAI. Two English training shards, filtered for conversational sentences. ODC-By 1.0 for the collection. Source pages have their own rights. [Common Crawl terms](https://commoncrawl.org/terms-of-use).
- Saizheng Zhang et al., [Personalizing Dialogue Agents](https://arxiv.org/abs/1801.07243), 2018. [PersonaChat train_none_original](https://huggingface.co/datasets/OmarAbdelbary/persona-chat/tree/0f9f35a1c4705877c5546e4864aba99d3423bcb9). Only the two conversational turns per row were used. Candidate replies were excluded.

## Evaluation and overlap filtering

Keith Vertanen and Per Ola Kristensson, [Enron Mobile Email Dataset](https://keithv.com/software/enronmobile/), 2011. Mai Hoang Dao, Catherine Lai and Peter Bell, [MaiChat](https://doi.org/10.7488/ds/8083), 2026, CC BY-SA 4.0. Feanor Labs, [Auri iPhone Keyboard Benchmark 2026](https://github.com/Feanor-Labs/auri-keyboard-benchmark-2026/blob/27dd9106ae6837f60229b2b5f94cc81ae7f536ca/language-corpus.json), CC BY 4.0.
Hannah Rashkin et al., [EmpatheticDialogues](https://huggingface.co/datasets/facebook/empathetic_dialogues), 2019. Only the original test split is used for evaluation. The [Common Voice sentence collection](https://github.com/common-voice/common-voice/blob/b4a397a35f35ec504cbf1e5d1836bd96d571aeac/server/data/en/sentence-collector.txt) and [MASSIVE](https://huggingface.co/datasets/AmazonScience/massive) are used to reproduce historical exclusions from this test set. Neither contributes training examples.

The release includes trained weights, a vocabulary, code and aggregate results. It does not bundle the source corpora. Dataset license labels describe the individual sources. They do not assign a license to this release.
