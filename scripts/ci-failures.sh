#!/bin/bash
# What a red `check.yml` run actually failed on, read through `gh api`.
#
#   scripts/ci-failures.sh [PR]     the PR's head commit (default: this branch's PR)
#   scripts/ci-failures.sh --main   the last few merge-queue runs, i.e. main's health
#   scripts/ci-failures.sh --run ID one run by id (a merge-queue run from --main, say)
#
# For each failed job it fetches the log and prints the lines that name the
# failure (`error:`, `✘`, `recorded an issue`, SwiftLint `Violation`, a step's
# `##[error]`), and keeps the whole log under $TMPDIR for anything more. It reads
# the run for the PR's *head* commit, so a red run left over from a superseded
# push never shows up, and it separates the jobs that failed from the ones a newer
# push cancelled and from `check`, which is only the summary of the others.
#
# Every part of this cost cloud sessions real time to rediscover: a short log
# tail misses the failure (logs run to hundreds of KB), artifact and log
# download URLs can be blocked where `gh api` is not, a red `check` was read as a
# failure of its own, logs were pulled for a run a newer push had cancelled, and
# a flake already red on main was "fixed" again in each PR it hit. `--main`
# answers that last one first.
set -euo pipefail

REPO="${BLURT_REPO:-AssemblyAI/blurt}"
WORKFLOW="check.yml"
PATTERN='error:|✘|recorded an issue|Violation|##\[error\]|Test Case .* failed|fatal error'
MAX_LINES="${BLURT_CI_LINES:-40}"

command -v gh >/dev/null 2>&1 || {
  echo "error: gh is not installed" >&2
  exit 1
}

# Job id, status, conclusion and name of every job in run $1, tab-separated.
jobs_of() {
  gh api "repos/$REPO/actions/runs/$1/jobs?per_page=100" \
    --jq '.jobs[] | [.id, .status, (.conclusion // "-"), .name] | @tsv'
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
  run="$(gh api "repos/$REPO/actions/runs/$2" --jq '[.id, .status, (.conclusion // "-"), .html_url] | @tsv')"
  label="run $2"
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
    --jq '.workflow_runs[0] | [.id, .status, (.conclusion // "-"), .html_url] | @tsv')"
  label="PR #$pr head ${sha:0:7}"
  if [ -z "$run" ]; then
    echo "$label: no $WORKFLOW run yet."
    exit 0
  fi
fi
IFS=$'\t' read -r run_id run_status run_conclusion run_url <<<"$run"
echo "$label: $WORKFLOW run $run_id is $run_status/$run_conclusion"
echo "  $run_url"

failed=()
cancelled=()
running=()
while IFS=$'\t' read -r id status conclusion name; do
  [ "$name" = "check" ] && continue
  case "$conclusion" in
    failure | timed_out) failed+=("$id"$'\t'"$name") ;;
    cancelled) cancelled+=("$name") ;;
  esac
  [ "$status" = "completed" ] || running+=("$name")
done < <(jobs_of "$run_id")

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
  exit 0
fi

dir="$(mktemp -d "${TMPDIR:-/tmp}/ci-failures.XXXXXX")"
for entry in "${failed[@]}"; do
  id="${entry%%$'\t'*}"
  name="${entry#*$'\t'}"
  log="$dir/$id.log"
  echo
  echo "=== FAILED: $name (job $id; full log: $log)"
  if ! gh api "repos/$REPO/actions/jobs/$id/logs" >"$log" 2>/dev/null; then
    echo "  (log not available yet)"
    continue
  fi
  # Drop the timestamp GitHub prefixes to every log line.
  hits="$(grep -E -- "$PATTERN" "$log" | sed 's/^[0-9-]*T[0-9:.]*Z //' | head -n "$MAX_LINES" || true)"
  if [ -n "$hits" ]; then
    printf '%s\n' "$hits" | sed 's/^/  /'
  else
    echo "  (no line matched; the last lines:)"
    tail -n 20 "$log" | sed 's/^/  /'
  fi
done
echo
echo "Before debugging a failure your diff can't explain: scripts/ci-failures.sh --main"
