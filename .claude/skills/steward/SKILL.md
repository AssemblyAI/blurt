---
name: steward
description: How to watch a Blurt pull request through CI, review and the merge queue — what to do on each CI result, review comment, conflict or dequeue. Read on every PR-activity event, and whenever asked to watch, babysit or get a PR mergeable.
---

# Stewarding a Blurt PR

Conventions for watching a PR here, read fresh on every event. They narrow the defaults of whatever
is driving the watch; they grant nothing — no approving, no merging, no access you don't already
have. The reasoning behind each lives in `CLAUDE.md` › "Getting a PR to green fast"; read that once
per session rather than copying it here.

## On every event

1. **Read the PR at its head**: `scripts/ci-failures.sh <PR>`. It reads the head commit's run only,
   so a red run from a superseded push never shows up; it separates failed jobs from cancelled ones
   and from `check`, which only summarizes the others.
2. **Check for a conflict and the queue**: `gh api repos/AssemblyAI/blurt/pulls/<PR>` →
   `mergeable_state`. A dequeue doesn't always send an event, so look every time.
3. **Read new review comments**, inline and on the conversation, before pushing anything.
4. **If nothing is actionable, say nothing.** A run still in progress is not news.

## CI red

- **Can the diff explain it?** If not, run `scripts/ci-failures.sh --main` before debugging. A
  failure that is also red in the merge queue is `main`'s: say so once on the PR, with the run, and
  don't "fix" it here. For a 30-minute timeout (`cancelled` / `timed_out`), compare job step
  durations against `main`'s merge-queue runs before assuming a runner flake.
- **Fetching logs while a run is still `in_progress`**: `gh run view --log-failed` refuses until
  every job finishes. Pull a completed failed job's log directly with
  `gh api --allow-escape-sequences repos/AssemblyAI/blurt/actions/jobs/<job_id>/logs` (needs
  unsandboxed execution for the Azure Blob redirect), or read compiler errors inside the sandbox via
  `gh api repos/AssemblyAI/blurt/check-runs/<job_id>/annotations`.
- **Re-run failed jobs only when `main` shows the same failure** — stricter than "one re-run per
  job". The repo fixes flakes at their root and has no retries (a settled decision, mechanized).
  `rerun-failed-jobs` is refused until the whole run has finished.
- **Fix every failure the run names in one commit**, run `scripts/check.sh --portable`, then push
  once: each push cancels the ~21-minute run in progress. A CI-only UI-test failure gets
  diagnostics pushed with the first speculative fix, not the second.
- Never skip, disable, quarantine or excuse a test or an audit finding to get green.

## Conflicts and the merge queue

- **Merge `origin/main` into the branch only for a real conflict** (or a dequeue for one). The queue
  retests against `main` anyway, and every merge restarts CI. Never rebase or force-push.
- **Dequeued for `CI_FAILURE`**: the queue's run is the one to read, not the head's (which passed).
  `scripts/ci-failures.sh <PR>` reports it after the head run, labelled "in the merge queue"; for
  an older queue run, `scripts/ci-failures.sh --main` lists them and `--run <ID>` reads one. Then
  treat it as CI red above: a failure `main` shares is `main`'s.
- **Dequeued while still "mergeable"**: the clash is with a PR queued ahead.
  `git merge-tree --write-tree --name-only HEAD origin/<their-branch>` finds it.
- **After any merge of `main`**: look for what a clean merge hides — a helper defined twice, code
  `main` changed in a file this branch moved, a new caller of a default this branch removed — and
  run `check.sh --portable` before pushing.
- **A dequeue turns auto-merge off.** `main` enforces both classic branch protection (`check`) and
  the `merge-queue-main` ruleset (`bypass_actors: []`, so even admins go through the merge queue).
  After pushing the fix, check `gh api repos/AssemblyAI/blurt/pulls/<PR> --jq .auto_merge`. If it
  is `null` and the user asked for the PR to merge, queue it again with
  `gh pr merge <PR> --auto --squash` (if org OAuth restrictions block that mutation, tell the user
  to click Enable auto-merge); otherwise tell them it needs re-queuing. A fixed PR doesn't go back
  into the queue on its own.
- Queueing or merging is the user's call. Say when the PR is ready; don't do it.

## Stacked PRs

Prefer waiting for the parent PR to merge. When a change can't wait:

- **Keep the child PR's GitHub base branch set to `main`**, never retargeted to the parent branch:
  `.github/workflows/check.yml` only triggers on `pull_request: branches: [main]` (and
  `merge_group`), so targeting a feature branch suppresses CI completely.
- **Open the child as a draft, without auto-merge, until every parent has merged.** Its squash
  carries the parents' changes, so queueing it early lands them too and leaves the parents with
  nothing to merge. Say at the top of the description which PRs it builds on.
- **Fetch each parent's branch again before every push** and merge it if it moved: a parent's CI fix
  doesn't reach the child on its own, and the child's run fails on the parent's old bug. After a
  parent squash-merges into `main`, drop its pre-squash commits with
  `git rebase --onto origin/main <old-parent-head> <branch>` if needed.
- **Resolve a conflict once**, in whichever PR merges first. If that is the child, check
  `git diff origin/main..HEAD` on the parent before touching any conflict — resolving a conflict on a
  superseded parent can silently revert newer fixes from the child. GitHub doesn't mark a
  squash-merged parent merged, so close it by hand with a comment naming the child.

## Reviews

- Do a reviewer's small asks, answer on their thread, resolve what you addressed.
- A larger ask (a multi-file refactor, an API change, design feedback) gets a proposal to the user,
  not a push.
- Verify a bot's finding against the code before acting on it. A finding marked optional or nit
  rides along with the next push rather than starting one.

## The description

Keep the PR body in step with every commit you push: `Fixes #N`, each follow-up fix, and an
unticked "`scripts/check.sh` passes" box unless CI has passed it.
