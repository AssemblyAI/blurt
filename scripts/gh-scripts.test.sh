#!/usr/bin/env bash
# Exercise release.sh's workflow dispatches and the GitHub API queries in
# ci-failures.sh and open-issues.sh. All gh calls go to the stub below.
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
if [ "$1" = workflow ] && [ "$2" = run ]; then
  [ "$3" != "${GH_FAIL_WORKFLOW:-}" ] || exit 1
  exit 0
fi
[ "$1" = api ] || exit 1
shift
path="" filter="" allow_esc=0
while [ $# -gt 0 ]; do
  case "$1" in
    --paginate) ;;
    --allow-escape-sequences) allow_esc=1 ;;
    --jq) filter="$2"; shift ;;
    *) path="$1" ;;
  esac
  shift
done
if [ "${GH_REQUIRE_ALLOW_ESC:-0}" = 1 ] && [ "$allow_esc" = 0 ] && [[ "$path" == */logs ]]; then
  echo "the response contains terminal escape sequences; pass --allow-escape-sequences to output it anyway" >&2
  exit 1
fi
file="$GH_FIXTURES/$(printf '%s' "$path" | tr '/?&=:' '_____')"
[ -f "$file" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
if [ -n "$filter" ]; then jq -r "$filter" "$file"; else cat "$file"; fi
SH
chmod +x "$TMP/bin/gh" || exit 1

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
echo "== release.sh =="
mac_call="workflow run release-bump.yml --repo o/r --ref main -f version="
ios_call="workflow run testflight-bump.yml --repo o/r --ref main -f build="
calls() {
  local actual=""
  if [ -f "$GH_FIXTURES/calls.log" ]; then actual="$(cat "$GH_FIXTURES/calls.log")"; fi
  if [ "$actual" = "$2" ]; then result "$1" ok; else result "$1" "unexpected gh calls [$actual]"; fi
}
run release.sh --help
exits "release help" 0
calls "help makes no request" ""
run release.sh
exits "no implicit release" 2
calls "missing target makes no request" ""
run release.sh all
exits "unknown release target" 2
calls "unknown target makes no request" ""
run release.sh mac ios
exits "extra arguments rejected" 2
calls "extra arguments make no request" ""
run release.sh mac
exits "request a Mac patch" 0
calls "only the Mac bump" "$mac_call"
run release.sh ios
exits "request an iOS build" 0
calls "only the TestFlight bump" "$ios_call"
both_calls="$mac_call"$'\n'"$ios_call"
run release.sh both
exits "request both bumps" 0
calls "each bump exactly once" "$both_calls"
for failed in mac ios; do
  if [ "$failed" = mac ]; then fail_workflow=release-bump.yml; else fail_workflow=testflight-bump.yml; fi
  GH_FAIL_WORKFLOW="$fail_workflow" run release.sh both
  exits "a rejected $failed dispatch fails the command" 1
  calls "the other dispatch still runs once" "$both_calls"
  has "retry just $failed" "retrying scripts/release.sh $failed"
done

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
condensed="$(grep -c '^  ' <<<"$OUT")"
result "  …~150 matching lines condense to a handful" "$([ "$condensed" -le 12 ] && echo ok || echo "$condensed lines")"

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

# A run's job-list request can fail independently of the run metadata request.
# Missing fixture = the stub returns HTTP 404; this is not an empty job list.
run_json 503 failure 2026-12-04T12:00:00Z | fixture "repos/o/r/actions/runs/503"
run ci-failures.sh --run 503
exits "an unavailable job list fails the diagnostic" 1
has "  …identifies the unavailable run" "Could not list jobs for run 503"
hasnt "  …does not infer cancellations" "No job failed outright"
hasnt "  …does not report a clean run" "No failed jobs"

queue_runs "$(run_json 503 failure 2026-12-04T12:00:00Z gh-readonly-queue/main/pr-42-abc)"
run ci-failures.sh 42
exits "an unavailable merge-queue job list fails the diagnostic" 1
has "  …identifies the queue run" "Could not list jobs for run 503"
hasnt "  …does not infer a queue cancellation" "No job failed outright"

run_json 505 success 2026-12-04T12:00:00Z | fixture "repos/o/r/actions/runs/505"
run ci-failures.sh --run 505
exits "an unavailable job list fails even for a successful run" 1
has "  …identifies the unavailable successful run" "Could not list jobs for run 505"
hasnt "  …does not claim there were no job failures" "No failed jobs"

# An actual empty successful job list is different from a failed request.
run_json 504 success 2026-12-04T12:00:00Z | fixture "repos/o/r/actions/runs/504"
echo '{"jobs":[]}' | fixture "repos/o/r/actions/runs/504/jobs?per_page=100"
run ci-failures.sh --run 504
exits "a successful empty job list remains a successful diagnostic" 0
has "  …reports no known failed jobs" "No failed jobs."

GH_REQUIRE_ALLOW_ESC=1 run ci-failures.sh --run 500
exits "retries log fetch with --allow-escape-sequences when wrapper requires it" 0
has "  …and condenses the retried log" "Sources/BlurtEngine/Pipe.swift:3:1: error: cannot find 'x' in scope"

jobs_json 9002 | fixture "repos/o/r/actions/runs/502/jobs?per_page=100"
run_json 502 failure 2026-12-04T12:00:00Z | fixture "repos/o/r/actions/runs/502"
echo '[{"path":"Sources/BlurtEngine/Foo.swift","start_line":12,"annotation_level":"failure","message":"missing import"}]' \
  | fixture "repos/o/r/check-runs/9002/annotations"
run ci-failures.sh --run 502
exits "falls back to check-run annotations when log download fails" 0
has "  …reporting the fetch error" "log unavailable: gh: Not Found (HTTP 404)"
has "  …and printing annotations" "Sources/BlurtEngine/Foo.swift:12: failure: missing import"

# ---------------------------------------------------------------------------
echo "== open-issues.sh =="

run open-issues.sh --help
exits "--help exits 0" 0
has "  …and prints the usage" "scripts/open-issues.sh --help"
run open-issues.sh --bogus
exits "an unknown argument exits 2" 2

pr() { jq -n --argjson n "$1" --arg body "$2" --argjson merged "${3:-null}" \
  '{number: $n, body: $body, merged_at: $merged}'; }
{
  pr 700 $'Fixes #10.\n\nAlso closes O/R#11 and fixes other/repo#14.'
  pr 701 'Work towards #12, see the notes.'
  pr 702 'RESOLVES: #13'
  pr 703 ''
} | jq -s . | fixture "repos/o/r/pulls?state=open&per_page=100"
{
  pr 650 'abandoned'
  pr 651 'landed' '"2026-12-01T00:00:00Z"'
} | jq -s . | fixture "repos/o/r/pulls?state=closed&per_page=100"

issue() { # NUMBER BODY [LABEL]
  jq -n --argjson n "$1" --arg body "$2" --arg label "${3:-}" \
    '{number: $n, title: "Issue \($n)", body: $body,
      labels: (if $label == "" then [] else [{name: $label}] end)}'
}
{
  issue 10 'one'
  issue 11 'two'
  issue 12 'three'
  issue 13 'four'
  issue 14 'five'
  issue 15 $'Blocked on #701\r\n\r\nBuilds on #701 and #650; #651 merged; see other/repo#701 and https://github.com/o/r/pull/703.' blocked
  issue 16 'linked in the sidebar'
  issue 17 'linked, then unlinked'
  issue 18 $'Blocked on #702\n\nNo label, so its labels field is empty.'
  jq -n '{number: 703, title: "A PR", body: "", labels: [], pull_request: {}}'
} | jq -s . | fixture "repos/o/r/issues?state=open&per_page=100"
for n in 10 11 12 13 14 15 16 17 18; do echo '[]' | fixture "repos/o/r/issues/$n/timeline?per_page=100"; done
echo '[{"event":"cross-referenced","source":{"issue":{"number":701,"state":"open","pull_request":{},"repository_url":"https://api.github.com/repos/O/R"}}},
       {"event":"cross-referenced","source":{"issue":{"number":701,"state":"open","pull_request":{},"repository_url":"https://api.github.com/repos/other/repo"}}},
       {"event":"cross-referenced","source":{"issue":{"number":99,"state":"open"}}},
       {"event":"cross-referenced","source":{"issue":{"number":650,"state":"closed","pull_request":{}}}}]' \
  | fixture "repos/o/r/issues/12/timeline?per_page=100"
echo '[{"event":"connected"}]' | fixture "repos/o/r/issues/16/timeline?per_page=100"
echo '[{"event":"connected"},{"event":"disconnected"}]' | fixture "repos/o/r/issues/17/timeline?per_page=100"

run open-issues.sh
exits "open-issues.sh runs" 0
has "  …counting issues, not PRs" "(5 of 9)"
hasnt "  …and listing no PR" "A PR"
has "  …'Fixes #10' takes #10" "#10 (PR #700)"
has "  …'closes O/R#11' (another case) takes #11" "#11 (PR #700)"
has "  …'RESOLVES: #13' takes #13" "#13 (PR #702)"
has "  …a connected link takes #16" "#16 (a linked PR)"
has "  …'fixes other/repo#14' leaves #14 open" "  #14  Issue 14"
has "  …an unlinked PR leaves #17 open" "  #17  Issue 17"
has "  …a mention without a keyword leaves #12 open" "  #12  Issue 12"
has "  …keeps same-number mentions from different repos distinct" "mentioned by open PR #701, other/repo#701 (no closing keyword)"
has "  …a 'blocked' label is shown" "#15  Issue 15  [blocked]"
has "  …and the 'Blocked on' first line" $'  Blocked on #701\n'
has "  …and what the body builds on" "builds on #650 (closed, never merged), #701 (open PR), #703 (open PR)"
has "  …an unlabelled issue keeps its 'Blocked on' line" $'  Blocked on #702\n'
has "  …and its refs" "builds on #702 (open PR)"
hasnt "  …but not a merged PR" "#651"
hasnt "  …nor an issue the timeline mentions" "#99"

if [ "$fails" -eq 0 ]; then
  echo "gh scripts: all tests passed"
else
  echo "gh scripts: TESTS FAILED"
fi
exit "$fails"
