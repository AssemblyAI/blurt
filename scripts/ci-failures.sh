#!/bin/bash
# What a red `check.yml` run actually failed on, read through `gh api`.
#
#   scripts/ci-failures.sh [PR]     the PR's head commit (default: this branch's PR),
#                                   then its merge-queue run if that failed since
#   scripts/ci-failures.sh --main   the last few merge-queue runs, i.e. main's health
#   scripts/ci-failures.sh --run ID one run by id (a merge-queue run from --main, say)
#   scripts/ci-failures.sh --help   this text
#
# For each failed job it fetches the log and prints the lines that name the
# failure (`error:`, `✘`, `recorded an issue`, SwiftLint `Violation`, a step's
# `##[error]`), and keeps the whole log under $TMPDIR for anything more. It reads
# the run for the PR's *head* commit, so a red run left over from a superseded
# push never shows up, and it separates the jobs that failed from the ones a newer
# push cancelled and from `check`, which is only the summary of the others.
#
# A PR the merge queue dropped for CI_FAILURE is green at its head: the queue
# tested it on its own branch (gh-readonly-queue/main/pr-<N>-<base>). So after the
# head run, a PR's latest merge_group run is reported too when it failed and is
# newer than a head run that passed.
#
# The matched lines are condensed. A Swift Testing `#expect` that fails to
# compile reports `macro expansion #expect:2:6: error: …`, naming no file; the
# `File.swift:LINE:COL` it came from sits on the next line (or, failing that, a
# few lines above), so that location is printed in front of the message. The
# `` `- error:`` echo under each diagnostic's source excerpt is dropped, checkout
# paths are cut back to the repository, and a message repeated at the same
# location prints once with its count — one compile error was ~120 identical
# lines before, none of them naming the file.
#
# Every part of this cost cloud sessions real time to rediscover: a short log
# tail misses the failure (logs run to hundreds of KB), artifact and log
# download URLs can be blocked where `gh api` is not, a red `check` was read as a
# failure of its own, logs were pulled for a run a newer push had cancelled, a
# flake already red on main was "fixed" again in each PR it hit (`--main`
# answers that one first), and a queue dequeue read as "No failed jobs."
set -euo pipefail

REPO="${BLURT_REPO:-AssemblyAI/blurt}"
WORKFLOW="check.yml"
PATTERN='error:|✘|recorded an issue|Violation|##\[error\]|Test Case .* failed|fatal error'
MAX_LINES="${BLURT_CI_LINES:-40}"

# The header's first paragraph and the usage block under it.
usage() {
  awk 'NR == 1 { next } /^#$/ && ++blank == 2 { exit } { sub(/^# ?/, ""); print }' "$0"
}

case "${1:-}" in
  -h | --help)
    usage
    exit 0
    ;;
  --main | --run | "") ;;
  *[!0-9]*)
    echo "error: unknown argument '$1'" >&2
    usage >&2
    exit 2
    ;;
esac

command -v gh >/dev/null 2>&1 || {
  echo "error: gh is not installed" >&2
  exit 1
}

# Job id, status, conclusion and name of every job in run $1, tab-separated.
jobs_of() {
  gh api "repos/$REPO/actions/runs/$1/jobs?per_page=100" \
    --jq '.jobs[] | [.id, .status, (.conclusion // "-"), .name] | @tsv'
}

# The fields a run is read as, tab-separated: what report_run takes.
RUN_FIELDS='[.id, .status, (.conclusion // "-"), .html_url, .created_at] | @tsv'

# condense LOG: the lines of LOG that name a failure, condensed as the header
# describes — a macro-expansion error gets its source location, the echo under a
# diagnostic's excerpt goes, a checkout path is cut back to the repository, and
# repeats print once with a count. GitHub's timestamp prefix is dropped first.
# POSIX awk only: macOS runs this under BWK awk.
condense() {
  sed 's/^[0-9-]*T[0-9:.]*Z //' "$1" | PATTERN="$PATTERN" awk '
    # /Users/runner/work/blurt/blurt/Tests/X.swift -> Tests/X.swift
    function relpath(path, i, k, best) {
      best = 0
      for (k = 1; k <= nroots; k++) {
        i = index(path, "/" roots[k] "/")
        if (i > 0 && (best == 0 || i < best)) best = i
      }
      return best ? substr(path, best + 1) : path
    }
    function shorten(line) {
      if (!match(line, /\/[^ :]*\.swift:[0-9]+/)) return line
      return substr(line, 1, RSTART - 1) relpath(substr(line, RSTART, RLENGTH)) substr(line, RSTART + RLENGTH)
    }
    function emit(key) {
      if (!(key in count)) order[++n] = key
      count[key]++
    }
    function flush() {
      emit((fallback != "" ? fallback ": " : "") pending)
      pending = ""
    }
    BEGIN { nroots = split("Sources Tests App Packages scripts evals tools", roots, " ") }
    {
      line = $0
      echo = line ~ /^ *\|.*`- (error|warning|note):/
      hit = !echo && line ~ ENVIRON["PATTERN"]
      hasloc = match(line, /[^ `]*\.swift:[0-9]+:[0-9]+/)
      if (hasloc) loc = relpath(substr(line, RSTART, RLENGTH))
      if (pending != "") {
        if (hasloc && !hit) {
          emit(loc ": " pending)
          pending = ""
        } else if (hit || ++since > 2) {
          flush()
        }
      }
      if (hasloc) lastloc = loc
      if (!hit) next
      if (line ~ /^macro expansion .*: error:/) {
        pending = line
        fallback = lastloc
        since = 0
        next
      }
      emit(shorten(line))
    }
    END {
      if (pending != "") flush()
      for (i = 1; i <= n; i++) print order[i] (count[order[i]] > 1 ? "  (×" count[order[i]] ")" : "")
    }
  '
}

any_failed=0
log_dir=""

# report_run LABEL RUN: RUN is a run's RUN_FIELDS. Prints its state, the jobs
# still running or cancelled, and each failed job's condensed log.
report_run() {
  local run_id run_status run_conclusion run_url
  IFS=$'\t' read -r run_id run_status run_conclusion run_url _ <<<"$2"
  echo "$1: $WORKFLOW run $run_id is $run_status/$run_conclusion"
  echo "  $run_url"

  local job_rows
  # Process substitution hides the job-list command's status from the loop.
  # A failed request is not evidence that no jobs failed.
  if ! job_rows="$(jobs_of "$run_id")"; then
    echo "Could not list jobs for run $run_id; job status is unknown." >&2
    return 1
  fi
  local failed=() cancelled=() running=() id status conclusion name
  while IFS=$'\t' read -r id status conclusion name; do
    [ -n "$id" ] || continue
    [ "$name" = "check" ] && continue
    case "$conclusion" in
      failure | timed_out) failed+=("$id"$'\t'"$name") ;;
      cancelled) cancelled+=("$name") ;;
    esac
    [ "$status" = "completed" ] || running+=("$name")
  done <<<"$job_rows"

  if [ "${#running[@]}" -gt 0 ]; then
    echo "Still running (${#running[@]}):"
    printf '  - %s\n' "${running[@]}" | cut -c1-72
    echo "  (rerun-failed-jobs is refused until every job in the run has finished)"
  fi
  if [ "${#cancelled[@]}" -gt 0 ]; then
    echo "Cancelled, not failed (a newer push or a timeout, not your code):"
    printf '  - %s\n' "${cancelled[@]}" | cut -c1-72
  fi
  if [ "${#failed[@]}" -eq 0 ]; then
    if [ "$run_conclusion" = "failure" ]; then
      echo "No job failed outright — the red 'check' summary comes from the cancellations above."
    elif [ "${#running[@]}" -gt 0 ]; then
      echo "No failed jobs so far."
    else
      echo "No failed jobs."
    fi
    return 0
  fi

  any_failed=1
  [ -n "$log_dir" ] || log_dir="$(mktemp -d "${TMPDIR:-/tmp}/ci-failures.XXXXXX")"
  local entry log log_err err_summary annotations hits
  for entry in "${failed[@]}"; do
    id="${entry%%$'\t'*}"
    name="${entry#*$'\t'}"
    log="$log_dir/$id.log"
    log_err="$log_dir/$id.err"
    echo
    echo "=== FAILED: $name (job $id; full log: $log)"
    if ! gh api "repos/$REPO/actions/jobs/$id/logs" >"$log" 2>"$log_err"; then
      if grep -q -- '--allow-escape-sequences' "$log_err" \
        && gh api --allow-escape-sequences "repos/$REPO/actions/jobs/$id/logs" >"$log" 2>"$log_err"; then
        :
      else
        err_summary="$(tr -s '[:space:]' ' ' <"$log_err" | sed 's/^ //; s/ $//' | cut -c1-160)"
        if [ -n "$err_summary" ]; then
          echo "  (log unavailable: $err_summary)"
        else
          echo "  (log not available yet)"
        fi
        annotations="$(gh api "repos/$REPO/check-runs/$id/annotations" \
          --jq '.[] | "\(.path):\(.start_line): \(.annotation_level): \(.message)"' 2>/dev/null \
          | head -n "$MAX_LINES" || true)"
        if [ -n "$annotations" ]; then
          echo "  check-run annotations:"
          printf '%s\n' "$annotations" | sed 's/^/    /'
        fi
        continue
      fi
    fi
    hits="$(condense "$log" | head -n "$MAX_LINES" || true)"
    if [ -n "$hits" ]; then
      printf '%s\n' "$hits" | sed 's/^/  /'
    else
      echo "  (no line matched; the last lines:)"
      tail -n 20 "$log" | sed 's/^/  /'
    fi
  done
}

if [ "${1:-}" = "--main" ]; then
  echo "Last merge-queue runs of $WORKFLOW (what tests main):"
  gh api "repos/$REPO/actions/workflows/$WORKFLOW/runs?event=merge_group&per_page=6" \
    --jq '.workflow_runs[] | [.id, .status, (.conclusion // "-"), .created_at, .head_branch] | @tsv' \
    | while IFS=$'\t' read -r id status conclusion created branch; do
      echo "  $created  $status/$conclusion  run $id  ${branch#gh-readonly-queue/main/}"
      if [ "$conclusion" = "failure" ]; then
        jobs_of "$id" | awk -F'\t' '$3 == "failure" || $3 == "timed_out" { print "      failed: " $4 }'
      fi
    done
  echo "A job failing here as well as on your PR is main's problem, not your diff's."
  exit 0
fi

if [ "${1:-}" = "--run" ]; then
  [ -n "${2:-}" ] || {
    echo "usage: $0 --run RUN_ID" >&2
    exit 1
  }
  report_run "run $2" "$(gh api "repos/$REPO/actions/runs/$2" --jq "$RUN_FIELDS")"
else
  pr="${1:-}"
  if [ -z "$pr" ]; then
    branch="$(git symbolic-ref -q --short HEAD || true)"
    [ -n "$branch" ] || {
      echo "error: detached HEAD; pass the PR number" >&2
      exit 1
    }
    pr="$(gh api "repos/$REPO/pulls?head=${REPO%%/*}:$branch&state=open" --jq '.[0].number // empty')"
    [ -n "$pr" ] || {
      echo "error: no open PR for branch '$branch' — $WORKFLOW runs only on PRs to main and in the merge queue" >&2
      exit 1
    }
  fi

  sha="$(gh api "repos/$REPO/pulls/$pr" --jq '.head.sha')"
  run="$(gh api "repos/$REPO/actions/workflows/$WORKFLOW/runs?head_sha=$sha&per_page=1" \
    --jq ".workflow_runs[0] // empty | $RUN_FIELDS")"
  label="PR #$pr head ${sha:0:7}"
  if [ -z "$run" ]; then
    echo "$label: no $WORKFLOW run yet."
    exit 0
  fi
  report_run "$label" "$run"

  # A head run that passed says nothing about the merge queue, which tests the
  # PR on a branch of its own: a CI_FAILURE dequeue shows up only in that run.
  IFS=$'\t' read -r _ _ head_conclusion _ head_created <<<"$run"
  if [ "$head_conclusion" = "success" ]; then
    queue="$(gh api "repos/$REPO/actions/workflows/$WORKFLOW/runs?event=merge_group&per_page=100" \
      --jq "[.workflow_runs[] | select(.head_branch | test(\"^gh-readonly-queue/[^/]+/pr-$pr-\"))][0] // empty | $RUN_FIELDS")"
    if [ -n "$queue" ]; then
      IFS=$'\t' read -r _ _ queue_conclusion _ queue_created <<<"$queue"
      case "$queue_conclusion" in
        failure | timed_out)
          if [[ "$queue_created" > "$head_created" ]]; then
            echo
            echo "The merge queue's run failed after the head run passed (a CI_FAILURE dequeue):"
            report_run "PR #$pr in the merge queue" "$queue"
          fi
          ;;
      esac
    fi
  fi
fi

if [ "$any_failed" -eq 1 ]; then
  echo
  echo "Before debugging a failure your diff can't explain: scripts/ci-failures.sh --main"
fi
