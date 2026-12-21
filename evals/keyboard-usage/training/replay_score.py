"""replay_score.py TAG split... : score large replays, from the working folder. Clean text must be unchanged; phone events must end as intended."""

import json
import sys

VOCAB = set(open("scratch/words.txt").read().split())
d = json.load(open("big.json"))


def norm(s):
    return s.replace("’", "'").lower().strip()


for split in sys.argv[2:]:
    got = {}
    for line in open(f"{sys.argv[1]}.{split}.log", errors="ignore"):
        line = line.lstrip("\u200b")
        if line.startswith(f"PHRASE|{split}|Engine|"):
            p = line.rstrip("\n").split("|")
            got[p[3]] = p[-2]
    by: dict[str, dict[str, int]] = {}
    bad: list[tuple[str, ...]] = []
    for x in d[split]:
        if x["keys"] not in got:
            continue
        out, want = norm(got[x["keys"]]), norm(x["target"])
        a = by.setdefault(x["group"], dict(n=0, ok=0, words=0, changed=0, context=0, other=0))
        a["n"] += 1
        if split.startswith("clean"):
            ow, ww = out.split(), want.split()
            a["ok"] += out == want
            a["words"] += len(ww)
            a["changed"] += sum(o != w for o, w in zip(ow, ww, strict=False)) + abs(
                len(ow) - len(ww)
            )
            # A known word replaced by different letters is the harmful case.
            # Restoring an apostrophe or fixing an unknown spelling is not.
            for o, w in zip(ow, ww, strict=True) if len(ow) == len(ww) else []:
                if o != w and o.replace("'", "") != w.replace("'", ""):
                    a["valid" if w in VOCAB else "unknown"] = (
                        a.get("valid" if w in VOCAB else "unknown", 0) + 1
                    )
            a["length"] = a.get("length", 0) + (len(ow) != len(ww))
            a["known"] = a.get("known", 0) + sum(w in VOCAB for w in ww)
            if out != want:
                bad.append((want, out))
        else:
            ow, ww = out.split(), want.split()
            ok = out == want
            a["ok"] += ok
            ctx = ow[: len(ww) - 1] == ww[:-1]
            a["context"] += not ctx
            # Neither the typed nor the intended word: a third word was inserted.
            a["other"] += (
                ctx and not ok and " ".join(ow[len(ww) - 1 :]) not in (x["typed"], x["want"])
            )
            if not ok:
                bad.append((x["group"], x["typed"], x["want"], " ".join(ow[-2:])))
    print(split, "replayed", sum(a["n"] for a in by.values()), "of", len(d[split]))
    for g, a in sorted(by.items()):
        if split.startswith("clean"):
            print(
                f"  {g:10} sentences unchanged {a['ok']}/{a['n']} = {a['ok'] / a['n']:.4f}   words changed {a['changed']}/{a['words']} = {a['changed'] / a['words']:.5f}   known word rewritten {a.get('valid', 0)}/{a['known']} = {a.get('valid', 0) / a['known']:.5f}   unknown rewritten {a.get('unknown', 0)}   word count changed {a.get('length', 0)}"
            )
        else:
            print(
                f"  {g:10} correct {a['ok']}/{a['n']} = {a['ok'] / a['n']:.4f}   context damaged {a['context']}   third word {a['other']}"
            )
    json.dump(bad, open(f"{sys.argv[1]}.{split}.bad.json", "w"), indent=0)
