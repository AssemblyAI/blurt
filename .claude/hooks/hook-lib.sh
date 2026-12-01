#!/usr/bin/env bash
# Shared helpers for this repo's Claude Code hooks. Sourced, never executed, and
# side-effect-free at source time — each hook still owns its own `set -euo
# pipefail` and its own exit policy.

# Echo the `tool_input.file_path` from the hook payload on stdin, or nothing when
# the payload has no file path (a non-file tool) or can't be parsed. The one
# definition of the payload contract: all three hooks read the same field, and a
# copy in each meant a change to the shape — or a python3 fallback — was three
# edits, with a hook that silently resolved an empty path just no-opping.
hook_file_path() {
  hook_tool_input file_path
}

# Echo the `tool_input.command` of a Bash call, or nothing for any other tool.
hook_command() {
  hook_tool_input command
}

# Echo the payload's top-level `cwd` (the session's working directory when the
# tool was called — a worktree's path while working in one), or nothing.
hook_cwd() {
  python3 -c 'import json,sys; print(json.load(sys.stdin).get("cwd",""))' 2>/dev/null || true
}

# Echo `tool_input.<$1>` from the payload on stdin, or nothing.
hook_tool_input() {
  python3 -c 'import json,sys; print(json.load(sys.stdin).get("tool_input",{}).get(sys.argv[1],""))' "$1" \
    2>/dev/null || true
}
