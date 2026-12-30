#!/bin/bash
# Shared by check-swift-size.sh, check-swift-lint-lite.sh, and
# swiftlint-analyze.sh: SwiftLint's `included` paths in one place, plus the
# parser that reads `.swiftlint.yml`'s `included:` list. Sourced, not run.

# Kept literal for fast per-edit hook startup; check-swift-size.sh --self-test
# pins this array to swiftlint_config_included against .swiftlint.yml.
# shellcheck disable=SC2034 # used by scripts that source this file
SWIFTLINT_INCLUDED=(Sources Tests App/Blurt/Blurt App/Blurt/Shared App/Blurt/BlurtUITests App/BlurtiOS App/Shared)

# swiftlint_config_included [CONFIG] → prints each entry under `included:` in
# .swiftlint.yml, one per line.
swiftlint_config_included() {
  local cfg="${1:-$REPO_ROOT/.swiftlint.yml}"
  awk '/^included:/ { on = 1; next } on && /^  - / { print $2; next } { on = 0 }' "$cfg"
}
