# CLAUDE.md

The canonical agent instructions live in [`AGENTS.md`](./AGENTS.md) — read that first. It is
tool-agnostic: the repository map, the settled decisions you must not reintroduce, the conventions,
and how to verify a change. How each part of the pipeline and the app shell works lives in
[`ARCHITECTURE.md`](./ARCHITECTURE.md): open the section for the code you are about to change
(`AGENTS.md`'s "Architecture reference" indexes it) rather than reading it front to back.

This file adds what is specific to Claude Code: the CI loop as cloud sessions have actually run it,
and the tooling wired up under `.claude/`.

## Getting a PR to green fast

A `check.yml` run takes ~21 minutes, so the time to merge is mostly the number of runs a PR needs.
The advice below comes from a month of cloud sessions (PRs #300–#492); each item cost at least one
run or a long detour, most of them more than once.

### The loop

1. **Run `scripts/check.sh --portable` before every push, Swift changes included.** It catches jscpd
   (copy/paste), invariant, shell, workflow and Markdown failures, and — with the Linux Swift
   toolchain and SwiftLint the `SessionStart` hook installs — `swift-format lint --strict`,
   `swiftlint lint --strict`, `design-sync.sh --check`, a Linux build of the `AssemblyAI` SDK and
   `check-linux-engine.sh` (an allowlisted slice of the engine and its tests, built and run):
   everything CI's `lint` job runs but the iOS typecheck, plus the SDK's compile errors and those
   of the allowlisted engine files and tests. The push gate (below) runs it on every `git push` and blocks a red one — fix what
   it names rather than skipping it. On a Mac, `scripts/check.sh --lint-only` is the same set plus
   the iOS typecheck.
2. **Write to what only CI checks.** From a web sandbox that is the engine's build and every test
   outside `check-linux-engine.sh`'s allowlist, `swiftlint analyze` and periphery (a property assigned but never read is the usual catch), and
   the iOS typecheck: the Linux toolchain has no Apple SDK. `AGENTS.md` › "Rules that cost a CI
   run" lists the compiler and opt-in lint rules recent PRs each spent a run on — strict memory
   safety, `MemberImportVisibility`, `variable_shadowing` and the rest.
3. **Watch the `lint` job first.** It turns red in minutes; `macos` runs the same checks but reports
   them only at the end of its build and tests.
4. **Push once per batch.** Each push — and each merge of `main` into the branch — cancels the run
   in progress and restarts the clock. When a run goes red, fix everything it names, then push.
   For a swift-format finding, run `swift-format format -i` on the file rather than guessing at a
   reflow.

### When CI is red

- **Start with `scripts/ci-failures.sh`** (this branch's PR, or `[PR]`). It reads the head commit's
  run — never a superseded one — separates failed jobs from cancelled ones and from `check`, which
  only summarizes the others, and greps each failed log for the lines that name the failure,
  each once with a count and a macro-expansion error with its `File.swift:LINE`. When the head run
  passed but the PR's merge-queue run failed since (a `CI_FAILURE` dequeue), it reports that run
  too. A short log tail misses the failure, and a sandbox's network policy may block artifact
  downloads (the `swift-format-patch` artifact, test screenshots) where `gh api` still works.
  Its sibling `scripts/open-issues.sh` answers "which open issues have no PR yet?", each with the
  unmerged PRs it builds on.
- **If your diff can't explain it, run `scripts/ci-failures.sh --main` first.** One timing flake was
  "fixed" five ways in five sessions (longer timeouts, poll counts, a `TestClock`) before one found
  the cause: a test helper doing a blocking `InputStream` read on the Swift concurrency pool,
  starving every other test. Never block the cooperative pool in a test (sync reads, semaphore
  waits) — run such work on `Thread.detachNewThread`. Re-run failed jobs only when `main` shows the
  same failure: the repo fixes flakes rather than retrying them (a settled decision, mechanized).
  `rerun-failed-jobs` is refused until every job in the run has finished.
- **A CI-only UI-test failure**: push diagnostics (element dumps, logged state) with the first
  speculative fix, not the second — a wrong guess costs a whole run.
- **Prefer `gh api` (REST)**: some sandboxes refuse GraphQL, which `gh pr …` and
  `gh pr merge --auto` use. `search/issues` needs `is:pr` or `is:issue` in the query.

### The merge queue

- `main` moves only through the merge queue: a direct merge returns 405, and pushes to `main` run
  no CI — the `merge_group` runs are what test it. Queue the PR (auto-merge) instead.
- **Don't merge `main` into a PR branch unless it conflicts**: the queue retests against `main`
  anyway.
- **Dequeued while still "mergeable"**: the clash is with a PR queued ahead of yours. Find it with
  `git merge-tree --write-tree --name-only HEAD origin/<their-branch>`. A dequeue notice doesn't
  always arrive — check `mergeable_state` and the `merge_group` runs yourself. Dequeued for
  `CI_FAILURE`: `scripts/ci-failures.sh <PR>` reads the queue's run after the head's.
- **After merging `main`, check what a clean merge can hide**: a helper now defined twice (two PRs
  added the same one), code `main` edited in a file your branch moved or split, a conformer or
  caller `main` added for a protocol default you removed. Then run `check.sh --portable` again —
  two PRs that each fit a size budget can merge into one that doesn't.
- **A dequeue turns auto-merge off**: after pushing the fix, `auto_merge` stays `null` and the PR
  sits green but unqueued. Check it and, if the user asked for the merge, re-enable it
  (`steward` › "Conflicts and the merge queue" has the calls).
- **Stacked PRs** (one built on another unmerged PR): keep the child a draft with no auto-merge until
  its parents merge, say so at the top of its description, merge each parent's head again before
  every push, resolve a conflict once in whichever merges first, and close a parent the child
  supersedes by hand. `steward` › "Stacked PRs" has the details.
- Prettier re-pads whole Markdown tables (`App/BlurtiOS/DESIGN.md`), so a one-row edit conflicts as
  a whole-table conflict: take `main`'s table and re-apply your row.

### PR hygiene

- Look for an existing PR before creating one (`pulls?head=AssemblyAI:<branch>`): someone may have
  opened it right after your push.
- An issue filed against an unmerged PR's code gets a `blocked` label or a `Blocked on #N` first
  line, removed when that PR merges; `scripts/open-issues.sh` shows both. Don't pick one up by
  stacking on the unmerged PR.
- Keep the description in step with every pushed commit: `Fixes #N`, each follow-up fix, and no
  ticked "`scripts/check.sh` passes" box from a sandbox that can't run it.
- A fork PR without maintainer edits can't be pushed to (403): carry the change in a new PR that
  keeps the contributor's commits. Never change `git config user.*`.
- **From a cloud session, carry every fork PR**, maintainer edits or not: the session can't attach
  `<user>/blurt` beside `AssemblyAI/blurt` (both check out to `blurt`). Fetch it
  (`git fetch origin pull/N/head`), branch from it so the contributor's commits stay theirs, add
  your fix, open a new PR that links the original, and close the original with a thanks. For a
  formatting or autocorrectable lint finding, `format-patch`'s `swift-format-patch` artifact now
  carries `swiftlint --fix` too, so one `git apply` clears both.
- A new workflow can't be dispatched, or even listed (404), until it is on the default branch.

## Hooks (`.claude/settings.json`)

- **`SessionStart` → `session-start.sh`** — cloud and Linux sandboxes only
  (`CLAUDE_CODE_REMOTE=true`); local macOS sessions exit at once. Installs the Linux Swift toolchain
  (`scripts/install-linux-swift.sh`) and SwiftLint (its GitHub release, pinned by version and
  checksum), then prints a preflight noting CI is the authority on green. About 30 s cold, hence
  the 600 s timeout. If `swift-format` or `swiftlint` is ever missing, re-run it:
  `CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR="$PWD" .claude/hooks/session-start.sh`
  (`install-linux-swift.sh` alone installs no SwiftLint).
- **`PreToolUse` (Bash) → `push-gate.sh`** — before any call that runs `git push`, runs
  `check.sh --portable` (~20 s) in the tree being pushed (a leading `cd DIR &&`, else the session's
  cwd — so a worktree's branch, not the main checkout) and blocks a red push with the failing
  checks. Before that, it blocks a cloud session's push without `swift-format` or `swiftlint`, and a
  push whose `HEAD` is `origin/main`'s own tip on another branch (a failed `checkout -b`: use
  `-B`). It runs _before_ the command, so blocking a chained call (`fix && commit && push`) means
  nothing in it ran; its message says so — run the fix as its own call. Prefix
  `BLURT_SKIP_PUSH_GATE=1` only for a push that must go out while `main` itself is red, and say so
  in the PR.
- **`PostToolUse` (Edit/Write) → `swift-format.sh`, `swiftlint.sh`, `swift-budgets.sh`** — on every
  edited `*.swift` file: format it with the repo's `.swift-format`; lint it with `--strict`; and run
  `check-swift-size.sh` (SwiftLint's file and type-body length limits), `check-swift-lint-lite.sh`
  (the opt-in rules, missing imports and private-to-sibling reads a text match can see) and, for tests, `check-test-clock.sh` (a wall-clock wait
  must say why). Lint findings come back as exit 2; the edit stands. The budgets need no toolchain.
- **`Pre`/`PostToolUse` (Bash) → `bash-swift-edits.sh`** — stamps the time before each Bash call,
  then gives every modified or untracked `.swift` file the command wrote the same three hooks, so
  Swift written by a python heredoc, `sed -i` or a scripted conflict resolve is formatted and
  linted like an Edit. It skips unmerged paths, and stops at 40 files — a checkout isn't an edit.

`scripts/hooks.test.sh` tests the hooks above (all but `session-start.sh`, which installs
toolchains): each runs on a JSON payload against scratch git repos, with stub `check.sh`,
`swift-format` and `swiftlint` that log their calls. `check.sh` runs it, `--portable` included —
change a hook's behaviour and its test in the same commit.

`check.sh`'s shellcheck step covers `.claude/hooks/*.sh` as well as `scripts/*.sh`: the hooks run on
every edit, so a quoting bug there corrupts a source file rather than failing a build. The
repo-root `.shellcheckrc` resolves their `source` lines however shellcheck is run. (`shfmt` covers
only `scripts/*.sh`.)

### The Swift toolchain on Linux

The web sandbox runs every part of the Swift toolchain that needs no Apple SDK.
`scripts/install-linux-swift.sh` (idempotent; it runs by hand in any Ubuntu 24.04 x86_64 sandbox)
installs Swift 6.2.4 — the 6.2 line CI's Xcode 26 ships — under `/opt/swift-6.2.4` and links
`swift`, `swiftc`, `swift-format` and `sourcekit-lsp` into `/usr/local/bin`. download.swift.org is
blocked there and Docker Hub's anonymous pull limit is shared, so it takes the official
`swift:6.2-noble` image's toolchain layer from `mirror.gcr.io`, pinned and verified by digest. To
move to a new Swift, change the script's version and digests together.

| What                                          | Runs on the web | How                                                                    |
| --------------------------------------------- | --------------- | ---------------------------------------------------------------------- |
| `swift-format lint --strict`                  | Yes             | `check.sh --portable` (push gate) and the `swift-format` hook per edit |
| `swiftlint lint --strict`                     | Yes             | `check.sh --portable` (push gate) and the `swiftlint` hook per edit    |
| `design-sync.sh --check`                      | Yes             | `check.sh --portable`, whenever `swift` is on PATH                     |
| `swift build --target AssemblyAI` (the SDK)   | Yes             | `check.sh --portable`: `os` and CryptoKit sit behind `#if canImport`   |
| An allowlisted engine slice and its tests     | Yes             | `check.sh --portable`: `check-linux-engine.sh` (below)                 |
| Engine build, tests, coverage                 | No              | The engine imports AVFoundation, CoreMedia, `os`, CryptoKit — CI only  |
| `swiftlint analyze`, periphery, iOS typecheck | No              | Need a build log or the iOS SDK — CI only                              |

`scripts/check-linux-engine.sh` (#596) copies an explicit allowlist of `Sources/BlurtEngine` files
that import only Foundation, Dispatch, Synchronization or nothing, and the `Tests/BlurtEngineTests`
files that use only those, into a generated SwiftPM package with `Package.swift`'s `strictSettings`
(read out of the file, not copied), then runs `swift build` and `swift test` — a full build, because
a SIL diagnostic such as a `Mutex` in a capture list (#578) passes `swiftc -typecheck`. A listed file
that no longer exists fails it. When a listed file starts using a type from an unlisted one, list
that file too if it is portable, else drop the dependent file and its tests from the allowlist. Its
cache lives outside the repo (`~/.cache/blurt-linux-engine/`): ~15 s cold, about a second warm.

`check.sh` without `--portable` (and `--lint-only`) still refuses to run off macOS: the toolchain
being present doesn't make the Apple SDK present.

**`swiftlint lint DIR` silently skips a directory outside `.swiftlint.yml`'s `included` list**: it
reports nothing and exits 0, however many violations the folder holds. Naming a _file_ lints it
(which is why the edit hook can flag a file the repo lint skips). So to ask "is this folder
lint-clean?", pass its files — `swiftlint lint --strict $(git ls-files 'DIR/*.swift')` — or add it
to `included` first. #609 took a false green from the directory form.

`.claude/hooks/swift-line-length.sh` is for a machine with no swift-format at all: it flags lines
over `.swift-format`'s limit, the one rule checkable with no toolchain, and stays quiet whenever
`swift-format` is present. It is **deliberately not registered** in `settings.json`; enable it with
one more entry in the Edit/Write `PostToolUse` list:

```json
{
  "type": "command",
  "command": "\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/swift-line-length.sh"
}
```

## Hookify rules (`.claude/hookify.*.local.md`)

Warn-only rules for the [hookify](https://github.com/anthropics/claude-plugins-official) plugin,
each from a mistake that cost real time. They need hookify installed — cloud sessions don't have
it, so there they never fire. They keep hookify's `.local.md` suffix, the only name it loads, and
`.gitignore` opts them back in.

| Rule                     | Fires on                                 | Why                                                                                                       |
| ------------------------ | ---------------------------------------- | --------------------------------------------------------------------------------------------------------- |
| `warn-zsh-unsplit-vars`  | `for x in $VAR;` / `git checkout … $VAR` | zsh doesn't word-split `$VAR`: a resolve committed conflict markers, and a cleanup loop deleted nothing   |
| `warn-blind-ours-theirs` | `git checkout --ours` / `--theirs`       | keeping one side whole can drop another PR's change to the same file — check what else landed on it first |

## Skills and subagents

Skills (`.claude/skills/`):

- **`check`** — how to decide whether the repo is green, including the macOS-only guard and the
  portable subset. Load it before claiming a change builds or passes.
- **`project-guardrails`** — the compressed "don't do this" list. `AGENTS.md`'s
  [Settled decisions](./AGENTS.md#settled-decisions--dont-reintroduce-these) list is the source of
  truth; keep the two in agreement when you change either. For the decisions
  `scripts/check-invariants.sh` mechanizes, the gate's `--self-test` pins a verbatim slice of both
  the row and the bullet, so rewording either fails until someone decides whether the rule
  survives. The rest is still yours to keep in sync.
- **`release`** — the ship pipeline (build → sign → notarize → staple → DMG → GitHub). User-invoked
  only: it has real, hard-to-undo side effects.
- **`launch-metrics`** — read-only launch KPI snapshot from the GitHub API.
- **`steward`** — how to watch a PR through CI, review and the merge queue; read on every
  PR-activity event (the PR-watching harness looks for it by name).

Subagents (`.claude/agents/`):

- **`swift6-concurrency-reviewer`** — after editing engine, Mac app or iPhone code that touches
  actors, async, the mic capture path, the dictation pipeline, or the keyboard's hand-off with the
  iPhone app (`BlurtiOSCore`'s model, `DictationCoordinator`, `KeyboardRecording`).
- **`macos-hig-reviewer`** — after editing views in `App/Blurt/` (wizard, settings, overlay). It
  diffs against `origin/main` itself. Mac only: the iPhone's native keyboard answers to the parity
  probes (`scripts/keyboard-parity.sh`, `scripts/keyboard-parity-matrix.sh`) and its screenshots
  (`scripts/ios-keyboard-shot.sh`).
- **`cleanup-reviewer`** — quality-only review (reuse, simplification/dead code, efficiency,
  altitude), one agent per angle, for `/simplify`-style passes. It loads `project-guardrails`
  itself and already knows the deliberately-dormant code.

**When you spawn any review subagent, have it invoke the `project-guardrails` skill rather than
restating the settled decisions in the prompt** — a hand-written copy wastes tokens and can leave
something out. This matters most on a dead-code or simplification pass, which is exactly when an
unbriefed agent proposes deleting the `TranscriptionContext` fields the prompt deliberately ignores
but the paste path and the developer-mode log rely on.

## Running locally

When someone asks how to run, build, or test Blurt locally, answer with the supplied scripts — not
raw `brew install` or hand-rolled `xcodebuild` invocations:

1. `scripts/bootstrap.sh` — one-time: `brew bundle` installs every Homebrew-managed dependency from
   `Brewfile` (Homebrew itself must already be installed).
2. `scripts/dev-build.sh` — the everyday loop: clean signed `Debug-Local` build, installed to
   `/Applications` as "Blurt Dev".
3. `open -a "Blurt Dev"` — run it.

[`CONTRIBUTING.md`](./CONTRIBUTING.md#local-setup) covers the prerequisites (Apple Silicon Mac, full
Xcode — not just the Command Line Tools, Homebrew, a free Apple Development certificate) and why the
scripts work the way they do.

For the iPhone app (`App/BlurtiOS`, the keyboard included), from the repo root:

1. `xcodebuild -downloadPlatform iOS` — one-time: the simulator runtime **matching this Xcode's iOS
   SDK**. An older runtime is refused at the destination ("iOS 26.5 is not installed"), even with
   simulators for it listed.
2. `scripts/ios-sim.sh` — build, boot a simulator, install, grant the microphone, launch.
   `BLURT_SIM_DEVICE="iPhone Air"` picks one; avoid the one a test run is using.
3. In the simulator: Settings › Apps › Blurt › Keyboards (or General › Keyboard › Keyboards › Add
   New Keyboard) — Blurt on, Allow Full Access; then **Start listening** in Blurt.

The simulator records through the Mac's microphone (`SimulatorAudioSource`), so dictation also needs
macOS to allow the **Simulator** app the microphone (Privacy & Security › Microphone) and the right
input under the Simulator's I/O › Audio Input — a refused microphone records silence rather than
failing. `scripts/ios-check.sh` runs the iPhone's quality gates (tests with the `BlurtiOSCore`
coverage floor, the accessibility audits, `swiftlint analyze`, periphery, the probe build);
`check.sh` runs it itself when this Mac has the matching runtime.

## Permissions

`.claude/settings.json` pre-allows the read-only and verification commands this repo needs: the
Swift build and test commands, `xcodegen generate`, the linters, `scripts/check.sh` in all three
modes and each standalone check it runs, `scripts/ci-failures.sh`, `scripts/open-issues.sh`, `scripts/dev-build.sh`, and the
iPhone and static-gate scripts. If you are prompted for a command that belongs in that set, add it
there rather than working around it.
