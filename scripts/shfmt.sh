#!/bin/bash
# shfmt-py 4.3.0 bundles upstream shfmt 3.15.0. Use the same binary release
# for edits and checks even when Homebrew and the CI image update separately.
set -eu
if ! command -v uv >/dev/null 2>&1; then
  echo "error: install uv to run the pinned shfmt (scripts/bootstrap.sh on macOS)" >&2
  exit 1
fi
exec uv tool run --from shfmt-py==4.3.0 shfmt "$@"
