#!/bin/bash
# Install the local toolchain used by scripts/check.sh.
# Brewfile is the single source of truth for Homebrew-managed dependencies.
#
# Verifies the end state rather than trusting `brew bundle`'s exit code, because
# most linters are optional in check.sh — `tool_ready` notes a skip and moves on
# when a tool is absent. A bootstrap that half-worked therefore doesn't surface as
# a red check run; it surfaces as quietly reduced coverage. So the question this
# script answers is not "did brew exit 0" but "would check.sh skip anything", and
# it exits non-zero, naming the remedy, whenever the answer is yes.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BREWFILE="$REPO_ROOT/Brewfile"

if ! command -v brew >/dev/null 2>&1; then
  echo "error: Homebrew is required. Install it from https://brew.sh and rerun scripts/bootstrap.sh." >&2
  exit 1
fi

if [ ! -f "$BREWFILE" ]; then
  echo "error: no Brewfile at $BREWFILE" >&2
  exit 1
fi

# The explicit `install` subcommand: bare `brew bundle` is a legacy alias for it.
# Its exit status is recorded rather than fatal — under errexit a failure here
# would abort before the diagnosis below, which is the half a stuck bootstrap
# actually needs.
echo "==> brew bundle install"
bundle_status=0
brew bundle install --file="$BREWFILE" || bundle_status=$?

echo "==> verify"

# The authority on "is the Brewfile satisfied": unlike `brew list`, this fails on
# a formula that is installed but unlinked, which is exactly the state a link
# conflict leaves behind.
check_status=0
brew bundle check --file="$BREWFILE" --verbose || check_status=$?

# brew collapses several different problems into one exit code, so sort each
# Brewfile formula into the state that determines its fix. Reading Homebrew's
# linked-keg records under $HOMEBREW_PREFIX/var/homebrew/linked is an internal
# detail, so it only ever refines the *message*; `brew bundle check` above stays
# the authority on whether the Brewfile is satisfied.
absent=""      # not installed at all
shadowed=""    # installed, unlinked, but another copy of the tool answers anyway
unusable=""    # installed, unlinked, and nothing answers
unreachable="" # installed and linked, yet still not on PATH
installed="$(brew list --formula --versions)"
linked_records="$(brew --prefix)/var/homebrew/linked"
while IFS= read -r formula; do
  [ -n "$formula" ] || continue
  on_path=0
  # check.sh probes the *binary*, so that — not the keg — is what has to exist
  # (every Brewfile formula installs a command of its own name).
  command -v "$formula" >/dev/null 2>&1 && on_path=1
  if ! grep -q "^$formula " <<<"$installed"; then
    absent="$absent $formula"
  elif [ ! -e "$linked_records/$formula" ]; then
    if [ "$on_path" -eq 1 ]; then
      shadowed="$shadowed $formula"
    else
      unusable="$unusable $formula"
    fi
  elif [ "$on_path" -eq 0 ]; then
    unreachable="$unreachable $formula"
  fi
done <<EOF
$(brew bundle list --formula --file="$BREWFILE")
EOF

status=0

if [ -n "$absent" ]; then
  echo "error: not installed:$absent" >&2
  echo "       rerun scripts/bootstrap.sh, or install singly: brew install$absent" >&2
  status=1
fi

# A link conflict is the failure worth explaining. Homebrew reports it as
# "Installing <formula> has failed!", which reads like a download or build
# problem. It isn't: the keg is installed and only the symlink into the prefix
# lost to an unmanaged file that already owns the name — typically a pip- or
# npm-installed shim of the same tool (this repo hit it with pip's `ruff` and
# `pytest`). One command fixes it, so print it rather than leaving it to be
# scrolled back to.
if [ -n "$unusable" ]; then
  echo "error: installed but not linked, and no other copy on PATH:$unusable" >&2
  echo "       list what would be replaced: brew link --overwrite --dry-run$unusable" >&2
  echo "       then link for real:          brew link --overwrite$unusable" >&2
  status=1
fi

# Not an error: a working copy answers, so check.sh runs the tool rather than
# skipping it. Still worth saying, because the version it runs is whatever that
# other install channel pinned, not what the Brewfile did.
if [ -n "$shadowed" ]; then
  echo "note: installed but not linked:$shadowed"
  echo "      something Homebrew doesn't manage owns those names in $(brew --prefix)/bin"
  echo "      (usually a pip- or npm-installed copy), and check.sh will run that copy:"
  for formula in $shadowed; do
    echo "        $(command -v "$formula")  (Homebrew's is unlinked)"
  done
  echo "      to hand them back to Homebrew: brew link --overwrite$shadowed"
  echo "      (add --dry-run first to list the files that would be replaced)"
fi

if [ -n "$unreachable" ]; then
  echo "error: installed and linked, but not on PATH:$unreachable" >&2
  echo "       check that $(brew --prefix)/bin is on PATH ahead of anything shadowing it." >&2
  status=1
fi

# A non-zero brew exit that none of the states above accounts for: defer to the
# output brew already printed rather than reporting a green bootstrap. `$shadowed`
# counts as accounted for — it is the one state that is deliberately not fatal.
if [ "$status" -eq 0 ] && [ -z "$shadowed" ] \
  && { [ "$bundle_status" -ne 0 ] || [ "$check_status" -ne 0 ]; }; then
  echo "error: brew bundle reported a failure (see its output above)." >&2
  status=1
fi

# Cache the verified scanner and shell formatter for offline checks.
echo "==> periphery"
"$REPO_ROOT/scripts/periphery.sh" version || status=1
echo "==> shfmt"
"$REPO_ROOT/scripts/shfmt.sh" --version || status=1

# jscpd isn't a Brewfile formula: check.sh's copy/paste gate runs the release
# pinned by tools/jscpd's lockfile, because the tokenizer decides what counts as a
# clone. The Brewfile's `node` supplies npm; `npm ci` reinstalls exactly the locked
# versions, so rerunning this repairs a drifted install.
echo "==> npm ci --ignore-scripts --prefix tools/jscpd"
if ! npm ci --ignore-scripts --prefix "$REPO_ROOT/tools/jscpd"; then
  echo "error: jscpd didn't install; retry with: npm ci --ignore-scripts --prefix tools/jscpd" >&2
  status=1
fi

# ruff, mypy, pytest and coverage.py for the evals, locked in evals/uv.lock —
# outside the Brewfile because coverage has to share pytest's interpreter. uv
# (from the Brewfile) fetches a matching Python itself if none is installed.
echo "==> uv sync --project evals --locked"
if ! uv sync --project "$REPO_ROOT/evals" --locked; then
  echo "error: the evals' Python tools didn't install; retry with: uv sync --project evals --locked" >&2
  status=1
fi

# The repo's own git hooks (.githooks/pre-commit formats and lints staged
# Markdown), versioned with the code rather than left in .git/hooks. Never over
# a hooks path someone already chose: that would silently switch off their
# hooks (a commit signer, git-lfs's pre-push).
hooks_path="$(git -C "$REPO_ROOT" config --get core.hooksPath || true)"
if [ -z "$hooks_path" ]; then
  echo "==> git config core.hooksPath .githooks"
  git -C "$REPO_ROOT" config core.hooksPath .githooks
elif [ "$hooks_path" != ".githooks" ]; then
  echo "note: core.hooksPath is already $hooks_path, so .githooks/pre-commit (the Markdown check) is off;"
  echo "      run it from your own pre-commit hook, or: git config core.hooksPath .githooks"
fi

if [ "$status" -ne 0 ]; then
  exit 1
fi

echo "==> done"
echo "Every Brewfile tool, Periphery, shfmt, jscpd and the Python tools are installed."
