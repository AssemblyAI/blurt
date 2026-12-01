# CLAUDE.md

This repository's canonical agent instructions live in [`AGENTS.md`](./AGENTS.md) — read that first.
It is tool-agnostic and covers the repository map, the settled decisions you must not reintroduce,
the conventions, and how to verify a change. How each part of the pipeline and the app shell works
lives in [`ARCHITECTURE.md`](./ARCHITECTURE.md): don't read it front to back — open the section for
the code you are about to change (`AGENTS.md`'s "Architecture reference" indexes it).

## Getting a PR to green fast

A `check.yml` run takes ~21 minutes, so the time to merge is mostly the number of runs a PR needs.

1. **Run `scripts/check.sh --portable` before every push, Swift changes included.** It catches jscpd
   (copy/paste), invariant, shell, workflow and Markdown failures, and — with the Linux Swift
   toolchain and SwiftLint the web `SessionStart` hook installs — `swift-format lint --strict`,
   `swiftlint lint --strict` and `design-sync.sh --check`: everything CI's `lint` job runs but the
   iOS typecheck. The `push-gate` hook (below) runs it for you on every `git push` and blocks the
   push when it fails — fix what it names rather than skipping it. On a Mac,
   `scripts/check.sh --lint-only` is the same set plus the iOS typecheck.
2. **Know what only CI checks from a web sandbox**: the build and every test, `swiftlint analyze`
   and periphery (a property assigned but never read is the usual catch; both read a build log), and
   the iOS typecheck. The Linux toolchain has no Apple SDK, and the engine imports AVFoundation,
   CoreMedia, `os` and CryptoKit, so none of those can run there. `AGENTS.md` › "Rules that
   cost a CI run" lists the opt-in rules recent PRs each spent a run on (`variable_shadowing`,
   `one_declaration_per_file`, `type_contents_order`, `multiline_function_chains`,
   `MemberImportVisibility`, swift-format's one-argument-per-line) — write to them up front.
3. **Watch the `lint` job first.** It runs `check.sh --lint-only` and turns red in minutes; `macos`
   runs the same checks but reports them only at the end of its build and tests.
4. **Push once per batch.** Each push cancels the run in progress and restarts the clock. When a run
   goes red, fix everything it names — on the web, run the local `swift-format format -i` on the
   named files rather than guessing at a reflow (the `swift-format-patch` artifact can't be
   downloaded there; see below) — then push.

`AGENTS.md` › Verifying your work › Working without a macOS toolchain has the same rules in
tool-agnostic form.

## What cost recent web sessions time

Collected from a month of cloud sessions (PRs #300–#492). Each item cost at least one CI run or a
long detour, most of them more than once. The ones a hook or script could take over now live there:
the push gate's missing-linter and pushed-`main`'s-tip checks, the `bash-swift-edits` hook, the
`macos-hig-reviewer`'s shell, the no-fallbacks invariant and `scripts/ci-failures.sh`.

**Reading CI from the sandbox**

- **Start with `scripts/ci-failures.sh`** (this branch's PR, or `[PR]`): it reads the head commit's
  run, separates failed jobs from cancelled ones and from the `check` summary, and greps each failed
  job's log for the lines that name the failure. A short log tail misses them, and a sandbox's
  network policy may block artifact downloads (the `swift-format-patch` artifact, test screenshots)
  where `gh api` still works.
- **Before debugging a failure your diff can't explain, run `scripts/ci-failures.sh --main`.** One
  timing flake was "fixed" five ways in five sessions (longer timeouts, poll counts, a `TestClock`)
  before one found the cause: a test helper doing a blocking `InputStream` read on the Swift
  concurrency pool, starving every other test. Never block the cooperative pool in a test (sync
  reads, semaphore waits); run such work on `Thread.detachNewThread`. Re-run failed jobs only when
  `main` shows the same failure — the repo fixes flakes rather than retrying them (AGENTS.md's
  settled decisions).
- **Prefer `gh api` (REST)**: some sandboxes refuse GraphQL, which `gh pr …` and
  `gh pr merge --auto` use. `search/issues` needs `is:pr` or `is:issue` in the query.
- **A CI-only UI-test failure**: push diagnostics (element dumps, logged state) with the first
  speculative fix, not the second — a wrong guess costs a whole run.

**The merge queue**

- `main` moves only through the merge queue: a direct merge returns 405, and pushes to `main` run
  no CI — the `merge_group` runs are what test it. Queue the PR (auto-merge) instead.
- **Don't merge `main` into a PR branch unless it conflicts**: each merge cancels the ~21-minute
  run, and the queue retests against `main` anyway.
- **Dequeued with "mergeable" still showing**: the clash is with a PR queued ahead of yours. Find it
  with `git merge-tree --write-tree --name-only HEAD origin/<their-branch>`. A dequeue notice
  doesn't always arrive — check `mergeable_state` and the `merge_group` runs yourself.
- **After merging `main`, check what a clean merge can hide**: a helper now defined twice (two PRs
  added the same one), code `main` edited in a file your branch moved or split, a conformer or
  caller `main` added for a protocol default you removed. Then run `check.sh --portable` again.
- Prettier re-pads whole Markdown tables (`App/BlurtiOS/DESIGN.md`), so a one-row edit conflicts
  as a whole-table conflict: take `main`'s table and re-apply your row.

**PR hygiene**

- Look for an existing PR before creating one (`pulls?head=AssemblyAI:<branch>`): someone may have
  opened it right after your push.
- Keep the description in step with every pushed commit: `Fixes #N`, each follow-up fix, and no
  ticked "`scripts/check.sh` passes" box from a sandbox that can't run it.
- A fork PR without maintainer edits can't be pushed to (403): carry the change in a new PR that
  keeps the contributor's commits. Never change `git config user.*`.
- A new workflow can't be dispatched, or even listed (404), until it is on the default branch.

This file adds only what is specific to Claude Code: the tooling wired up under `.claude/`.

## Hooks (`.claude/settings.json`)

| Hook                                               | What it does                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     |
| -------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `SessionStart` → `session-start.sh`                | Web/Linux sandboxes only (`CLAUDE_CODE_REMOTE=true`): installs the portable linters so `scripts/check.sh --portable` works — including the Linux Swift 6.2 toolchain (`scripts/install-linux-swift.sh`: swift-format, SourceKit, `swift` for design-sync) and SwiftLint (its GitHub release, pinned by version and checksum) — then prints a preflight noting CI is the authority on green. About 30 s on a cold container, hence its 600 s timeout. Local macOS sessions exit immediately.                                                                                                                                                                                                                                                                                                                                                                                                                                      |
| `PreToolUse` → `push-gate.sh`                      | Runs `scripts/check.sh --portable` (~20 s) before any Bash call that runs `git push`, in the tree being pushed (a leading `cd DIR &&`, else the session's cwd — so a worktree's branch, not the main checkout), and blocks the push (exit 2) with the failing checks when it is red — the "before every push" rule, made mechanical. It also blocks, before running anything, a cloud session's push without `swift-format` or `swiftlint` (it names the fix: re-run `session-start.sh`; `install-linux-swift.sh` alone installs no SwiftLint) and a push whose `HEAD` is `origin/main`'s tip on another branch (a failed `checkout -b`; use `-B`). The gate runs before the command, so when it blocks a chained call (`fix && commit && push`) nothing in it ran, and its message says so. Prefix the command with `BLURT_SKIP_PUSH_GATE=1` only for a push that must go out while `main` itself is red, and say so in the PR. |
| `PostToolUse` → `swift-format.sh`                  | Formats every edited `*.swift` file with the repo's `.swift-format` config, so edits are CI-clean by construction — `xcrun swift-format` on a Mac, the Linux toolchain's on the web. No-ops when the tool is absent.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             |
| `PostToolUse` → `swiftlint.sh`                     | Lints edited Swift files with `--strict` and surfaces violations immediately rather than at `check.sh` time — on the web too, with SourceKit from the Linux toolchain.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           |
| `PostToolUse` → `swift-budgets.sh`                 | Runs `check-swift-size.sh` (SwiftLint's file and type-body length limits), `check-swift-lint-lite.sh` (the opt-in SwiftLint/swift-format rules a text match can see) and, for test files, `check-test-clock.sh` (a wall-clock wait must say why) on the edited file. Needs no toolchain, so it works even where the two hooks above have nothing to run.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         |
| `Pre`/`PostToolUse` (Bash) → `bash-swift-edits.sh` | Stamps the time before every Bash call; after it, runs the three hooks above on each modified or untracked `.swift` file the command wrote (never an unmerged path, and not past 40 files — a checkout isn't an edit). So Swift written by a python heredoc, `sed -i` or a scripted conflict resolve is formatted and linted like an Edit.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       |

### The Swift toolchain on Linux

The web sandbox runs every part of the Swift toolchain that needs no Apple SDK.
`scripts/install-linux-swift.sh` (run by the `SessionStart` hook; idempotent, so run it by hand in
any Ubuntu 24.04 x86_64 sandbox — but it installs no SwiftLint, so to recover a cloud session re-run
`session-start.sh` instead) installs Swift 6.2.4 — the 6.2 line CI's Xcode 26 ships — under
`/opt/swift-6.2.4` and links `swift`, `swiftc`, `swift-format` and `sourcekit-lsp` into
`/usr/local/bin`. download.swift.org is blocked there and Docker Hub's anonymous pull limit is
shared, so it takes the official `swift:6.2-noble` image's toolchain layer from `mirror.gcr.io`,
pinned and verified by digest. To move to a new Swift, change the script's version and digests
together.

| What                                          | Runs on the web | How                                                                    |
| --------------------------------------------- | --------------- | ---------------------------------------------------------------------- |
| `swift-format lint --strict`                  | Yes             | `check.sh --portable` (push gate) and the `swift-format` hook per edit |
| `swiftlint lint --strict`                     | Yes             | `check.sh --portable` (push gate) and the `swiftlint` hook per edit    |
| `design-sync.sh --check`                      | Yes             | `check.sh --portable`, whenever `swift` is on PATH                     |
| Build, tests, coverage                        | No              | The engine imports AVFoundation, CoreMedia, `os`, CryptoKit — CI only  |
| `swiftlint analyze`, periphery, iOS typecheck | No              | Need a build log or the iOS SDK — CI only                              |

`check.sh` without `--portable` (and `--lint-only`) still refuses to run off macOS: the toolchain
being present doesn't make the Apple SDK present. `check.yml`'s `format-patch` job still publishes
swift-format's diff as a `swift-format-patch` artifact, for a session without the toolchain — on a
Mac or locally; the web sandbox's proxy refuses artifact downloads, so there run `swift-format`
itself.

`.claude/hooks/swift-line-length.sh` is for a machine with no swift-format at all: line width is the
one `.swift-format` rule checkable with no toolchain, so it flags over-long lines (reading the limit
from `.swift-format`) and stays quiet whenever `swift-format` is present and about to reflow the
file anyway. It is
**deliberately not registered** in `settings.json`, so it never runs as shipped — enable it by adding
a fourth `PostToolUse` entry beside the other three:

```json
{
  "type": "command",
  "command": "\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/swift-line-length.sh"
}
```

It is no substitute for `swift-format`: indentation, wrapping, and every other rule still need the
real tool, and `swift-format lint --strict` on CI remains the authority.

`check.sh`'s shellcheck step covers `.claude/hooks/*.sh` as well as `scripts/*.sh` — the hooks run on
every edit, so a quoting bug there corrupts a source file rather than merely failing a build. The
repo-root `.shellcheckrc` (`external-sources` plus two `source-path`s) resolves the `source` lines
however shellcheck is run, so linting one script alone is as clean as `check.sh`'s run over all of
them — no SC1091 for a library that isn't on the command line. (`shfmt` still covers only
`scripts/*.sh`.)

## Hookify rules (`.claude/hookify.*.local.md`)

Warn-only rules for the [hookify](https://github.com/anthropics/claude-plugins-official) plugin,
each from a mistake that cost real time. They need hookify installed and do nothing without it —
cloud sessions don't have it, so there they never fire. They
keep hookify's `.local.md` suffix — the only name it loads — and `.gitignore` opts them back in.

| Rule                     | Fires on                                 | Why                                                                                                       |
| ------------------------ | ---------------------------------------- | --------------------------------------------------------------------------------------------------------- |
| `warn-zsh-unsplit-vars`  | `for x in $VAR;` / `git checkout … $VAR` | zsh doesn't word-split `$VAR`: a resolve committed conflict markers, and a cleanup loop deleted nothing   |
| `warn-blind-ours-theirs` | `git checkout --ours` / `--theirs`       | keeping one side whole can drop another PR's change to the same file — check what else landed on it first |

## Skills (`.claude/skills/`)

- **`check`** — how to decide whether the repo is green, including the macOS-only guard and the
  portable subset. Load it before claiming a change builds or passes.
- **`project-guardrails`** — the compressed "don't do this" list. `AGENTS.md`'s
  [Settled decisions](./AGENTS.md#settled-decisions--dont-reintroduce-these) table is the fuller
  reference and the source of truth; keep the two in agreement when you change either. For the
  decisions `scripts/check-invariants.sh` mechanizes, that agreement is no longer on your
  honour: each rule pins a verbatim slice of its table row _and_ its skill bullet, so deleting or
  rewording either fails the gate's `--self-test` until someone decides whether the rule survives
  the edit. The rest of the list is still yours to keep in sync.
- **`release`** — the ship pipeline (build → sign → notarize → staple → DMG → GitHub). User-invoked
  only: it has real, hard-to-undo side effects.
- **`launch-metrics`** — read-only launch KPI snapshot from the GitHub API.

## Subagents (`.claude/agents/`)

- **`swift6-concurrency-reviewer`** — run after editing engine, Mac app or iPhone code that
  touches actors, async, the mic capture path, the dictation pipeline, or the keyboard's hand-off
  with the iPhone app (`BlurtiOSCore`'s model, `DictationCoordinator`, `ListeningWindow`).
- **`macos-hig-reviewer`** — run after editing views in `App/Blurt/` (wizard, settings, overlay).
  Mac only: the iPhone's keyboard is Apple's (KeyboardKit) and answers to the parity probe
  (`scripts/keyboard-parity.sh`) and the probe's screenshots (`scripts/ios-keyboard-shot.sh`).
- **`cleanup-reviewer`** — quality-only review (reuse, simplification/dead code, efficiency,
  altitude), one agent per angle. Use it for `/simplify`-style passes instead of writing the
  guardrails into an ad-hoc prompt: it loads `project-guardrails` itself and already knows the
  deliberately-dormant code.

**When you spawn a review subagent, have it invoke the `project-guardrails` skill rather than
restating the settled decisions in the prompt** — the skill is exactly that list, so a hand-written
copy is both wasted tokens and a chance to leave something out. This matters most on a dead-code or
simplification pass, which is precisely when an unbriefed agent proposes deleting the
`TranscriptionContext` fields the prompt deliberately ignores but the paste path and the
developer-mode log rely on.

## Running locally

When someone asks how to run, build, or test Blurt locally, answer with the supplied scripts —
not raw `brew install` or hand-rolled `xcodebuild` invocations:

1. `scripts/bootstrap.sh` — one-time: `brew bundle` installs every Homebrew-managed dependency
   from `Brewfile` (Homebrew itself must already be installed).
2. `scripts/dev-build.sh` — the everyday loop: clean signed `Debug-Local` build, installed to
   `/Applications` as "Blurt Dev".
3. `open -a "Blurt Dev"` — run it.

[`CONTRIBUTING.md`](./CONTRIBUTING.md#local-setup) covers the prerequisites (Apple Silicon Mac,
full Xcode — not just the Command Line Tools, Homebrew, a free Apple Development certificate)
and why the scripts work the way they do.

For the iPhone app (`App/BlurtiOS`, the keyboard included), from the repo root:

1. `xcodebuild -downloadPlatform iOS` — one-time: the simulator runtime **matching this Xcode's
   iOS SDK**. An older runtime is refused at the destination ("iOS 26.5 is not installed"), even
   with simulators for it listed.
2. `scripts/ios-sim.sh` — build, boot a simulator, install, grant the microphone, launch.
   `BLURT_SIM_DEVICE="iPhone Air"` picks one; avoid the one a test run is using.
3. In the simulator: Settings › Apps › Blurt › Keyboards (or General › Keyboard › Keyboards ›
   Add New Keyboard) — Blurt on, Allow Full Access; then **Start listening** in Blurt.

The simulator records through the Mac's microphone (`SimulatorAudioSource`), so dictation also
needs macOS to allow the **Simulator** app the microphone (Privacy & Security › Microphone) and
the right input under the Simulator's I/O › Audio Input — a refused microphone records silence
rather than failing. `scripts/ios-check.sh` runs the iPhone's quality gates (tests with the
`BlurtiOSCore` coverage floor, the accessibility audits (`scripts/ios-uitest.sh`), `swiftlint
analyze`, periphery, the probe build); `check.sh` runs it
itself when this Mac has the matching runtime.

## Permissions

`.claude/settings.json` pre-allows the read-only and verification commands this repo needs
(`swift test`, `swift build`, `scripts/install-linux-swift.sh`, `xcodegen generate`, the Debug `xcodebuild` invocation, the linters,
`scripts/check.sh` with and without `--portable` or `--lint-only`, the standalone checks it runs
(`check-invariants.sh`, `check-portability.sh`, `check-release-notes.sh`, `check-swift-size.sh`,
`check-swift-lint-lite.sh`, `check-test-clock.sh`, `design-sync.sh --check`,
`mutate.sh --list`), `ci-failures.sh`, `scripts/dev-build.sh`, and the iPhone scripts:
`ios-sim.sh`, `ios-test.sh`, `ios-check.sh`, `ios-typecheck.sh`, `ios-uitest.sh`, and the split-out
static gates, `swiftlint-analyze.sh` and `mac-static.sh`). If you find yourself
prompted for a command that belongs in that set, add it there rather than working around it.
