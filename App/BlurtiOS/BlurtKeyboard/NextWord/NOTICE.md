# Blurt Next Word English

The four-layer causal Transformer predicts the next English word after a space.
Its blocks are 256 wide. A projection on each side connects them to the 128-wide
word vectors, which the input and output share. Training started with new weights,
including the word vectors, and reused the previous model’s 16,384-entry vocabulary.
It uses SODA, BYU Chit-Chat, PersonaChat, Taskmaster and NUS SMS. The shorter
conversation pass leaves out SODA and adds Topical-Chat and the Blended Skill Talk
training split. Each training window contains up to 12 inputs and the next word
for each position. The [training notebook](../../../../evals/keyboard-usage/next_word.ipynb)
describes the earlier 128-wide recipe and lists what changed.

The preparation step filters common identifiers, masks SODA speakers, excludes
exact normalized matches with the evaluation messages and keyboard prompts,
and skips targets outside the vocabulary. No Blurt typing history, personal
messages or dictation audio from users of the app enter training.

The following credits cover the new weights and the existing vocabulary.
The original vocabulary also draws on Tatoeba, C4 and PhotoChat. Consider the
terms of each source before redistributing derivatives.

The [edit verifier](../../../../evals/keyboard-usage/edit.ipynb) learns to accept
or reject proposed spelling changes. Its 663,425 additional parameters reuse the
predictor’s frozen word vectors. Training uses the English typing events below,
plus adjacent-key, spacing and spelling examples derived from training prompts,
Taskmaster, SODA and BYU. Misspellings from the typing events are paired with
the intended word and with a nearby wrong word. It does not bundle training records or participant IDs.

## Training sources

- Hyunwoo Kim et al., [SODA](https://huggingface.co/datasets/allenai/soda), 2023. CC BY 4.0. English training dialogue turns with speaker names replaced.
- Tao Chen and Min-Yen Kan, [National University of Singapore SMS Corpus](https://doi.org/10.25540/WVM0-4RNX), English release of March 9, 2015. CC BY 4.0. [Source archive](https://github.com/kite1988/nus-sms-corpus).
- Bill Byrne et al., [Taskmaster-1](https://github.com/google-research-datasets/Taskmaster/tree/master/TM-1-2019), 2019. CC BY 4.0. User turns from the written training split.
- [Tatoeba](https://tatoeba.org/en/downloads) contributors. English sentences, CC BY 2.0 FR.
- Colin Raffel et al., [C4](https://huggingface.co/datasets/allenai/c4) via AllenAI. Three English training shards, filtered for conversational sentences. ODC-By 1.0 for the collection. Source pages have their own rights. [Common Crawl terms](https://commoncrawl.org/terms-of-use).
- Karthik Gopalakrishnan et al., [Topical-Chat](https://github.com/alexa/Topical-Chat/tree/7c939229cbcf6f55f6977b341a5a2f2fe982d53f), 2019. Training conversations, split into sentences. The repository lists CDLA-Sharing 1.0. Confirm the terms before redistributing derivatives.
- Eric Michael Smith et al., [Blended Skill Talk](https://huggingface.co/datasets/ParlAI/blended_skill_talk/tree/d7b0093243439fa5f0cd9663125cc47575ced2ea), 2020, via ParlAI. Free messages from the training split. The dataset card states no license. Confirm the terms before release.
- Saizheng Zhang et al., [Personalizing Dialogue Agents](https://arxiv.org/abs/1801.07243), 2018. [PersonaChat train_none_original](https://huggingface.co/datasets/OmarAbdelbary/persona-chat/tree/0f9f35a1c4705877c5546e4864aba99d3423bcb9). Only the two conversational turns per row were used. Candidate replies were excluded.
- BYU Perception, Control & Cognition Lab, [Chit-Chat Challenge](https://github.com/BYU-PCCL/chitchat-dataset) and [study](https://www.scitepress.org/Papers/2020/89399/89399.pdf). The [repository license](https://github.com/BYU-PCCL/chitchat-dataset/blob/master/LICENSE) lists MIT. Only filtered single messages from training participants are used. Check the scope of the text license before releasing text.
- Xiaoxue Zang, Lijuan Liu, Maria Wang, Yang Song, Hao Zhang and Jindong Chen, [PhotoChat](https://aclanthology.org/2021.acl-long.479/), 2021. [Google Research training files](https://github.com/google-research/google-research/tree/49a903f099d140bc4793760b115ded6cc2845e2b/multimodalchat/photochat/train) under the [repository data terms](https://github.com/google-research/google-research/blob/master/README.md), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Only normalized, filtered text turns were encoded. The pipeline excludes photo events, captions, IDs, URLs and media.

## Evaluation and overlap filtering

Katri Leino (2024), [ITE Typing dataset](https://doi.org/10.5281/zenodo.12528163),
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The training notebook uses
the English prompt list to exclude exact matches from next-word training.
The verifier uses changes from the English autocorrection file and the participant
and sentence IDs in the test sections to separate training, validation and test.
The reported task compares two known spellings on recorded interventions.
It does not estimate how often an ordinary clean message will be changed.

Blended Skill Talk’s validation and test splits are used for evaluation and overlap exclusions only. Because its training split now contributes to the model, scores on these splits measure the same kind of conversation. The ITE prompt sentences give a check from a different source.

The earlier model’s evaluation used [REALTALK](https://github.com/danny911kr/REALTALK/tree/48b3ab884a34baf659243d3188df478dd401a70a) and Topical-Chat.

Keith Vertanen and Per Ola Kristensson, [Enron Mobile Email Dataset](https://keithv.com/software/enronmobile/), 2011. Mai Hoang Dao, Catherine Lai and Peter Bell, [MaiChat](https://doi.org/10.7488/ds/8083), 2026, CC BY-SA 4.0. Feanor Labs, [Auri iPhone Keyboard Benchmark 2026](https://github.com/Feanor-Labs/auri-keyboard-benchmark-2026/blob/27dd9106ae6837f60229b2b5f94cc81ae7f536ca/language-corpus.json), CC BY 4.0.
Hannah Rashkin et al., [EmpatheticDialogues](https://huggingface.co/datasets/facebook/empathetic_dialogues), 2019. Only the original test split is used for evaluation. The [Common Voice sentence collection](https://github.com/common-voice/common-voice/blob/b4a397a35f35ec504cbf1e5d1836bd96d571aeac/server/data/en/sentence-collector.txt) and [MASSIVE](https://huggingface.co/datasets/AmazonScience/massive) are used to reproduce historical exclusions from this test set. Neither contributes training examples.

The keyboard bundles the trained weights and vocabulary. It excludes the source corpora. Dataset license labels describe the individual sources. They do not assign a license to this release.
