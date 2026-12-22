"""Choose the correction thresholds on typing37k's dev fold.
piece_tune.py make          write dev.json
piece_tune.py score TAG...  typos fixed and correct words changed on the dev fold"""

import json
import sys

import public_benchmarks as pb

fold = pb.fold
pb.fold = lambda sentence: "test" if fold(sentence) == "dev" else "other"
if sys.argv[1] == "make":
    keys = sorted({r["typed_text"] for r in pb.held_out() if pb.replayable(r["typed_text"])})
    (pb.WORK / "dev.json").write_text(json.dumps({"t37k": [{"keys": k} for k in keys]}))
    print(len(keys))
else:
    for tag in sys.argv[2:]:
        print(tag)
        pb.score_t37k(tag)
