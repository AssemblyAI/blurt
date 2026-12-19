#!/bin/bash
# SessionStart hook: prepare a Claude Code on the web (Linux) sandbox.
#
# Blurt is macOS-only, so it can't be built or tested here — but the portable
# checks (prettier / markdownlint / shellcheck / actionlint / zizmor /
# shfmt / jscpd / release.test.sh) can run, and so can every part of the Swift
# toolchain that needs no Apple SDK: swift-format, SourceKit (for SwiftLint) and
# the `swift` script design-sync runs. This hook installs all of them so
# `scripts/check.sh --portable` (and the push gate that runs it) covers Swift
# formatting, SwiftLint and the design tokens, then prints a one-line preflight
# so the session starts knowing CI (macos-26) is the authority on green.
#
# Local (macOS) sessions are untouched: the hook exits immediately unless
# CLAUDE_CODE_REMOTE=true. Idempotent — every install is guarded on
# `command -v`, so a warm (cached) container skips straight through. Installs
# degrade to a note rather than failing the hook: the portable check skips
# absent tools the same way check.sh always has.
#
# The Swift toolchain (scripts/install-linux-swift.sh: Swift 6.2.4 from the
# official image's layer, by digest) and SwiftLint (its GitHub release, by
# version and checksum) are the slow installs — about 40 s on a cold container —
# which is why settings.json gives this hook a longer timeout than the default.
set -uo pipefail

if [ "${CLAUDE_CODE_REMOTE:-}" != "true" ]; then
  exit 0
fi

note() { echo "session-start: $*"; }

# markdownlint-cli2 (npm) — check.sh's Markdown structural lint.
if ! command -v markdownlint-cli2 >/dev/null 2>&1; then
  npm install -g --ignore-scripts markdownlint-cli2@0.24.0 >/dev/null 2>&1 || note "markdownlint-cli2 install failed (npm)"
fi

# prettier (npm) — formatting authority for yml/yaml/md. Usually
# preinstalled in the web sandbox; this is a fallback.
if ! command -v prettier >/dev/null 2>&1; then
  npm install -g --ignore-scripts prettier@3.9.10 >/dev/null 2>&1 || note "prettier install failed (npm)"
fi

# jscpd (npm) — check.sh's copy/paste gate, from tools/jscpd's lockfile (the one
# version pin; check.sh prefers that copy). The tokenizer decides what counts as a
# clone, so another release could disagree with CI.
repo_root="$(cd "$(dirname "$0")/../.." && pwd)"
jscpd_dir="$repo_root/tools/jscpd"
if [ ! -x "$jscpd_dir/node_modules/.bin/jscpd" ]; then
  npm ci --ignore-scripts --prefix "$jscpd_dir" >/dev/null 2>&1 || note "jscpd install failed (npm ci --ignore-scripts --prefix tools/jscpd)"
fi

# The remote Swift sandbox is Linux x86_64. These standalone PyPI wheels
# have no dependencies. Review the wheel and update its SHA-256 with the
# version. Never fall back to running a source distribution's build hooks.
install_wheel() {
  printf '%s --hash=sha256:%s\n' "$1" "$2" \
    | pip3 install --quiet --only-binary=:all: --no-deps --require-hashes -r /dev/stdin >/dev/null 2>&1 \
    || note "$1 wheel install failed (pip)"
}

# ruff, mypy, pytest and coverage.py (uv) — the evals' gates, from evals/uv.lock
# (check.sh prefers evals/.venv). uv itself comes from pip, and PyPI is reachable
# here, which is what lets the whole Python gate run in --portable.
python_bin="$repo_root/evals/.venv/bin"
python_tools="ruff mypy pytest coverage"
python_missing=""
for tool in $python_tools; do
  [ -x "$python_bin/$tool" ] || python_missing="$python_missing $tool"
done
if ! command -v uv >/dev/null 2>&1 && command -v pip3 >/dev/null 2>&1; then
  install_wheel uv==0.13.15 58264a947daa2a6da71cd7d63542c0cb3369e70aec905fa13d936d7c67c93b28
fi
if [ -n "$python_missing" ]; then
  uv sync --project "$repo_root/evals" --locked >/dev/null 2>&1 \
    || note "evals' Python tools install failed (uv sync --project evals --locked)"
fi

# ShellCheck (pip) — static analysis for scripts/*.sh. shellcheck-py bundles a
# standalone binary. Keep the web sandbox off the older distro version.
# Ubuntu noble ships 0.9.0, which flags SC2015 info findings in scripts that
# CI's newer shellcheck accepts — a false red.
if ! command -v shellcheck >/dev/null 2>&1 && command -v pip3 >/dev/null 2>&1; then
  install_wheel shellcheck-py==0.11.0.1 1b274df81de5b000ff78db433e7328b87e52e3c38481c60f8e488c3095beef05
fi

# actionlint (go) — lints .github/workflows. Its GitHub release binaries are
# unreachable under the default network policy, but the Go module proxy is
# open, so build it from source via `go install`.
if ! command -v actionlint >/dev/null 2>&1 && command -v go >/dev/null 2>&1; then
  GOBIN=/usr/local/bin go install github.com/rhysd/actionlint/cmd/actionlint@v1.7.12 >/dev/null 2>&1 \
    || note "actionlint install failed (go install)"
fi

# zizmor (pip) — the security audit for .github/workflows. Published to PyPI as
# well as Homebrew, so pip is the one channel that works here; its GitHub release
# binaries are blocked by the same network policy that rules out actionlint's.
if ! command -v zizmor >/dev/null 2>&1 && command -v pip3 >/dev/null 2>&1; then
  install_wheel zizmor==1.33.1 49eb92a95347e7da58c3123e4d5b297dbb6fe8ecc328e9db68df14c08e25e151
fi

# The Swift toolchain — swift-format (check.sh lints with it, and the
# swift-format PostToolUse hook formats each edit), SourceKit (SwiftLint's
# SourceKit-backed rules load it) and `swift` itself (design-sync's token
# script). Before SwiftLint, so its smoke test runs with SourceKit present.
if ! command -v swift >/dev/null 2>&1; then
  "$repo_root/scripts/install-linux-swift.sh" >/dev/null 2>&1 \
    || note "Swift toolchain install failed (scripts/install-linux-swift.sh)"
fi

# SwiftLint (GitHub release) — `check.sh --portable` runs `swiftlint lint
# --strict` whenever it is on PATH, which makes the push gate catch the opt-in
# rules (type_contents_order, unused_parameter, async_without_await, …) that
# otherwise cost a ~21-minute CI run (#434). Pinned to the version CI's Homebrew
# installs, and checked against the release's checksum before it is unpacked:
# bump both together when CI's moves. The smoke test lints one file CI passes;
# a binary that can't (a missing SourceKit library, say) is removed rather than
# left to fail every push.
swiftlint_version="0.65.1"
swiftlint_sha256="caeed6f4a679c35539ffaf124f6c4ab4a8416917f7d8796279dc52b74026059d"
if ! command -v swiftlint >/dev/null 2>&1 && command -v unzip >/dev/null 2>&1; then
  swiftlint_tmp="$(mktemp -d "${TMPDIR:-/tmp}/swiftlint.XXXXXX")"
  swiftlint_url="https://github.com/realm/SwiftLint/releases/download/${swiftlint_version}/swiftlint_linux_amd64.zip"
  if curl -q --proto '=https' -fsSL -m 180 -o "$swiftlint_tmp/swiftlint.zip" "$swiftlint_url" \
    && echo "$swiftlint_sha256  $swiftlint_tmp/swiftlint.zip" | shasum -a 256 -c --status - \
    && unzip -q -o "$swiftlint_tmp/swiftlint.zip" swiftlint -d "$swiftlint_tmp" \
    && install -m 0755 "$swiftlint_tmp/swiftlint" /usr/local/bin/swiftlint; then
    if ! (cd "$repo_root" && swiftlint lint --strict --quiet -- Sources/BlurtEngine/BlurtError.swift) >/dev/null 2>&1; then
      rm -f /usr/local/bin/swiftlint
      note "swiftlint ${swiftlint_version} installed but failed its smoke test; removed (CI still lints)"
    fi
  else
    note "swiftlint ${swiftlint_version} install failed (download, checksum or unzip)"
  fi
  rm -rf "$swiftlint_tmp"
fi

# Preflight summary — this lands in the session context.
missing=""
for tool in prettier markdownlint-cli2 shellcheck actionlint zizmor swift swift-format swiftlint; do
  command -v "$tool" >/dev/null 2>&1 || missing="$missing $tool"
done
"$repo_root/scripts/shfmt.sh" --version >/dev/null 2>&1 || missing="$missing shfmt"
[ -x "$jscpd_dir/node_modules/.bin/jscpd" ] || missing="$missing jscpd"
for tool in $python_tools; do
  [ -x "$python_bin/$tool" ] || missing="$missing $tool"
done
echo "Blurt web sandbox: Linux Swift toolchain only — the build and tests run on CI (macos-26), the authority on green."
if [ -n "$missing" ]; then
  echo "Portable linters missing:${missing}. Resolve these before relying on 'scripts/check.sh --portable'."
else
  echo "Portable linters ready, swift-format and SwiftLint included. 'scripts/check.sh --portable' (run by the push gate) checks everything but the build and tests."
fi
exit 0
