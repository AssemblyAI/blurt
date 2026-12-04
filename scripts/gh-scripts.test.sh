#!/usr/bin/env bash
# Tests for the scripts that read GitHub through `gh api`: ci-failures.sh. It
# runs in no build, so a broken jq filter or log parser shows up only when a
# session leans on it mid-incident.
#
# `gh` is a stub on PATH that answers `gh api [--paginate] PATH [--jq EXPR]`
# from a fixture file named after PATH, running EXPR through jq as gh does, so
# the scripts' own filters are what is tested. A path with no fixture answers
# 404, as gh does. Plain bash and jq; no network. Run directly
# (scripts/gh-scripts.test.sh) or via scripts/check.sh.
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if ! command -v jq >/dev/null 2>&1; then
  echo "note: jq not installed; skipping the gh script tests"
  exit 0
fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fails=0
export GH_FIXTURES="$TMP/fixtures"
mkdir -p "$GH_FIXTURES" "$TMP/bin"

cat >"$TMP/bin/gh" <<'SH'
#!/usr/bin/env bash
echo "$*" >>"$GH_FIXTURES/calls.log"
[ "$1" = api ] || exit 1
shift
path="" filter=""
while [ $# -gt 0 ]; do
  case "$1" in
    --paginate) ;;
    --jq) filter="$2"; shift ;;
    *) path="$1" ;;
  esac
  shift
done
file="$GH_FIXTURES/$(printf '%s' "$path" | tr '/?&=:' '_____')"
[ -f "$file" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
if [ -n "$filter" ]; then jq -r "$filter" "$file"; else cat "$file"; fi
SH
chmod +x "$TMP/bin/gh"

# fixture PATH: stdin becomes the answer to `gh api PATH`.
fixture() { cat >"$GH_FIXTURES/$(printf '%s' "$1" | tr '/?&=:' '_____')"; }

# run SCRIPT ARGS...: sets RC and OUT (stdout and stderr together).
run() {
  local script="$1"
  shift
  rm -f "$GH_FIXTURES/calls.log"
  RC=0
  OUT="$(PATH="$TMP/bin:$PATH" TMPDIR="$TMP" BLURT_REPO=o/r bash "$REPO/scripts/$script" "$@" 2>&1)" || RC=$?
}

result() {
  if [ "$2" = ok ]; then printf '  ok   %s\n' "$1"; else
    printf '  FAIL %s — %s\n' "$1" "$2"
    fails=1
  fi
}
# has / hasnt LABEL TEXT: the last run's output does / doesn't contain TEXT.
has() { if [[ "$OUT" == *"$2"* ]]; then result "$1" ok; else result "$1" "no [$2] in: ${OUT:0:2000}"; fi; }
hasnt() { if [[ "$OUT" != *"$2"* ]]; then result "$1" ok; else result "$1" "unwanted [$2] in: ${OUT:0:2000}"; fi; }
exits() { if [ "$RC" = "$2" ]; then result "$1" ok; else result "$1" "exit $RC, wanted $2: ${OUT:0:500}"; fi; }

# ---------------------------------------------------------------------------
echo "== ci-failures.sh =="

for flag in --help -h; do
  run ci-failures.sh "$flag"
  exits "$flag exits 0" 0
  has "  …and prints the usage" "scripts/ci-failures.sh --run ID"
  has "  …the PR line too" "then its merge-queue run"
  result "  …without calling gh" "$([ ! -s "$GH_FIXTURES/calls.log" ] && echo ok || echo "gh was called")"
done
run ci-failures.sh --bogus
exits "an unknown flag exits 2" 2
has "  …naming it" "unknown argument '--bogus'"

# A job log in the shape of #576's (run 47411492574): each `#expect` that fails
# to compile prints `macro expansion …: error:` with no file, then its location
# on the next line, a source excerpt and a `- error:` echo of the message —
# repeated for every compile pass. Then a plain error with an absolute path, and
# a macro error whose location only appears a few lines above it.
ts() { printf '2026-12-04T19:46:%02d.%07dZ ' "$((RANDOM % 60))" "$RANDOM"; }
macro_site() { # LINE:COL
  ts && echo "macro expansion #expect:2:6: error: cannot use mutating member on immutable value: '\$0' is immutable"
  ts && echo "\`- /Users/runner/work/blurt/blurt/blurt/Tests/BlurtEngineTests/CaptureInterruptionTests.swift:$1: note: expanded code originates here"
  ts && echo "55 |     #expect(!watch.observe(frames: 100, at: almost))"
  ts && echo "   |     \`- note: in expansion of macro 'expect' here"
  ts && echo "   +--- macro expansion #expect ----------------------------------------"
  ts && echo "   |2 |   \$0.observe(frames: \$1,at: \$2)"
  ts && echo "   |  |      \`- error: cannot use mutating member on immutable value: '\$0' is immutable"
  ts && echo "   +--------------------------------------------------------------------"
  ts && echo
}
{
  ts && echo "[364/415] Compiling BlurtEngineTests CaptureInterruptionTests.swift"
  for _ in $(seq 24); do
    macro_site 55:53
    macro_site 56:98
    macro_site 64:52
  done
  for _ in 1 2; do
    ts && echo "/Users/runner/work/blurt/blurt/blurt/Sources/BlurtEngine/Pipe.swift:3:1: error: cannot find 'x' in scope"
    ts && echo " 3 | x"
    ts && echo "   | \`- error: cannot find 'x' in scope"
  done
  ts && echo "/Users/runner/work/blurt/blurt/blurt/Tests/BlurtEngineTests/AboveTests.swift:9:7: note: in expansion of macro 'expect' here"
  ts && echo "   +--- macro expansion #expect ----------------------------------------"
  ts && echo "   |1 | Testing.__checkValue(x)"
  ts && echo "macro expansion #expect:1:4: error: value of type 'Int' has no member 'y'"
  ts && echo "   |  |   (more of the excerpt)"
  ts && echo "   +--------------------------------------------------------------------"
  ts && echo "   (and the rest of the build)"
  ts && echo "##[error]Process completed with exit code 1."
} | fixture "repos/o/r/actions/jobs/9001/logs"

jobs_json() { # FAILED_JOB_ID: a run whose one other job passed
  printf '{"jobs":[{"id":%s,"status":"completed","conclusion":"failure","name":"compile"},' "$1"
  printf '{"id":1,"status":"completed","conclusion":"success","name":"lint"},'
  printf '{"id":2,"status":"completed","conclusion":"failure","name":"check"}]}\n'
}
run_json() { # ID CONCLUSION CREATED [HEAD_BRANCH]
  printf '{"id":%s,"status":"completed","conclusion":"%s","html_url":"https://x/runs/%s","created_at":"%s","head_branch":"%s"}' \
    "$1" "$2" "$1" "$3" "${4:-feature}"
}
jobs_json 9001 | fixture "repos/o/r/actions/runs/500/jobs?per_page=100"
echo '{"jobs":[{"id":3,"status":"completed","conclusion":"success","name":"compile"}]}' \
  | fixture "repos/o/r/actions/runs/400/jobs?per_page=100"
echo '{"head":{"sha":"abcdef1234567"}}' | fixture "repos/o/r/pulls/42"
echo "{\"workflow_runs\":[$(run_json 400 success 2026-12-04T10:00:00Z)]}" \
  | fixture "repos/o/r/actions/workflows/check.yml/runs?head_sha=abcdef1234567&per_page=1"
run_json 500 failure 2026-12-04T11:00:00Z | fixture "repos/o/r/actions/runs/500"

queue_runs() { # the merge_group listing, newest first
  echo "{\"workflow_runs\":[$(
    IFS=,
    echo "$*"
  )]}" | fixture "repos/o/r/actions/workflows/check.yml/runs?event=merge_group&per_page=100"
}

run ci-failures.sh --run 500
exits "--run reads one run" 0
has "  …its failed job" "=== FAILED: compile (job 9001"
hasnt "  …but not the check summary job" "FAILED: check"
has "  …a macro-expansion error gets its file:line in front" \
  "Tests/BlurtEngineTests/CaptureInterruptionTests.swift:55:53: macro expansion #expect:2:6: error: cannot use mutating member on immutable value: '\$0' is immutable  (×24)"
has "  …each call site its own line" "CaptureInterruptionTests.swift:56:98: macro expansion"
has "  …down to the third" "CaptureInterruptionTests.swift:64:52: macro expansion"
hasnt "  …the excerpt's echo of the message is dropped" "\`- error:"
hasnt "  …the checkout path is cut back to the repository" "/Users/runner"
has "  …a plain error's path too, its repeats counted" "  Sources/BlurtEngine/Pipe.swift:3:1: error: cannot find 'x' in scope  (×2)"
has "  …a location only above the macro error is used" \
  "Tests/BlurtEngineTests/AboveTests.swift:9:7: macro expansion #expect:1:4: error: value of type 'Int' has no member 'y'"
has "  …the step's error stays" "##[error]Process completed with exit code 1."
lines="$(grep -c '^  ' <<<"$OUT")"
result "  …~150 matching lines condense to a handful" "$([ "$lines" -le 12 ] && echo ok || echo "$lines lines")"

queue_runs "$(run_json 500 failure 2026-12-04T11:00:00Z gh-readonly-queue/main/pr-42-abc)" \
  "$(run_json 501 failure 2026-12-04T12:00:00Z gh-readonly-queue/main/pr-420-abc)"
run ci-failures.sh 42
exits "a PR green at its head" 0
has "  …reads the head run" "PR #42 head abcdef1: check.yml run 400 is completed/success"
has "  …which passed" "No failed jobs."
has "  …then the queue's newer, failed run" "PR #42 in the merge queue: check.yml run 500 is completed/failure"
has "  …saying what it means" "a CI_FAILURE dequeue"
has "  …with that run's failures" "=== FAILED: compile (job 9001"
has "  …and the --main pointer" "scripts/ci-failures.sh --main"

queue_runs "$(run_json 501 failure 2026-12-04T12:00:00Z gh-readonly-queue/main/pr-420-abc)"
run ci-failures.sh 42
hasnt "another PR's queue run (pr-420 is not pr-42) is not read" "merge queue"

queue_runs "$(run_json 500 failure 2026-12-04T09:00:00Z gh-readonly-queue/main/pr-42-abc)"
run ci-failures.sh 42
hasnt "a queue failure older than the passing head run is not read" "merge queue"

queue_runs "$(run_json 500 success 2026-12-04T11:00:00Z gh-readonly-queue/main/pr-42-abc)"
run ci-failures.sh 42
hasnt "a queue run that passed is not read" "merge queue"

if [ "$fails" -eq 0 ]; then
  echo "gh scripts: all tests passed"
else
  echo "gh scripts: TESTS FAILED"
fi
exit "$fails"
