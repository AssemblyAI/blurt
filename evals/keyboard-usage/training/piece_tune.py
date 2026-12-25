"""Choose the correction thresholds on typing37k's dev fold.
piece_tune.py make          write dev.json
piece_tune.py score TAG...  typos fixed and correct words changed on the dev fold"""

import argparse
import json

import public_benchmarks as pb

fold = pb.fold
pb.fold = lambda sentence: "test" if fold(sentence) == "dev" else "other"

parser = argparse.ArgumentParser(description="Prepare or score the typing37k dev fold.")
subparsers = parser.add_subparsers(dest="command", required=True)
subparsers.add_parser("make")
score_parser = subparsers.add_parser("score")
score_parser.add_argument("tags", nargs="+")
args = parser.parse_args()

if args.command == "make":
    keys = sorted({r["typed_text"] for r in pb.held_out() if pb.replayable(r["typed_text"])})
    (pb.WORK / "dev.json").write_text(json.dumps({"t37k": [{"keys": k} for k in keys]}))
    print(len(keys))
else:
    for tag in args.tags:
        print(tag)
        pb.score_t37k(tag)
