# English typing data

The iPhone app and keyboard bundle `App/BlurtiOS/BlurtKeyboard/EnglishUsage.txt`.
It contains word frequencies and ranked continuations. The keyboard reads it
locally and never learns from the user's documents.

## Rebuild

From the repository root, with Python 3.11 or 3.12 and uv installed, run

```bash
curl --fail --location https://huggingface.co/datasets/allenai/soda/resolve/fdc848ab0183208ea7808206c91c724414d0a071/train.parquet --output /tmp/soda-train.parquet
uv run --python 3.11 evals/keyboard-usage/english_usage.py /tmp/soda-train.parquet > /tmp/EnglishUsage.txt
cmp /tmp/EnglishUsage.txt App/BlurtiOS/BlurtKeyboard/EnglishUsage.txt
```

The generator checks the SHA-256 before reading the data. It uses the first
80,000 rows of the training split, taking the narrative and at most five turns
per conversation. It replaces the named participants with a placeholder.
Every word seen at least 60 times enters the vocabulary. A word keeps an
initial capital if at least 95% of its occurrences have one. The generator
applies the same rules to single letters and contractions as to other tokens.
The first rows store
the word and four times its base-two log frequency, rounded. Row numbers
starting at one give each word its ID. Zero represents a name in the input
and is never offered as a suggestion. Later rows map one or two space-separated
IDs to a tab and the ranked continuation IDs. The two-word list gets priority,
then the single-word list fills remaining slots.

The source is [SODA, Kim et al. (2023)](https://huggingface.co/datasets/allenai/soda),
licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
The generated file includes attribution. The resource contains the resulting vocabulary, frequency weights and ranks.
The keyboard uses these for next-word prediction and spelling fallback.
UIKit supplies partial-word completions using up to 192 preceding characters.
The public evaluation cases are never inputs to the generator.

## Checking typing quality

[Kebbie](https://github.com/sam-sandpaper/kebbie/tree/51ed220cdb137c9b17138a182731a74bac0d6670)
uses a different file, SODA's test split. The local comparison used its
100-sentence CLI setting, shuffle seed 31, noise seed 42 and English US layout.
The noise model's original download was unavailable. The
[archived English typo corpus](https://s3.us-east-2.amazonaws.com/gluon-ocr/models/typo-corpus-r1.txt)
reproduced the published counts of 2,531 typed words, 328 typos, 2,426 partial
words and 2,436 next-word queries.

The test adapter passed only the preceding text and typed letters to
`KeyboardSuggestions` on iOS 26.5, with straight apostrophes and automatic
capitalization disabled. It scored what Space committed and up to three
displayed choices, including the literal slot. Kebbie supplies the correct
context before each query. It also assigns a quarter of its score to swiping.
That component is zero for Blurt and every keyboard in the archived results.

These are engine comparisons. The adapter does not measure physical touches,
keyboard layout, or latency. The public sample was used for development.
For a separate sample, change the shuffle seed to 1309 and request 200
sentences. For actual keyboard interaction, use the
[Space probe](../../App/BlurtiOS/DESIGN.md#keys).
