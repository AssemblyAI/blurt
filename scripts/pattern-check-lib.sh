#!/bin/bash
# Shared by check-portability.sh and check-invariants.sh: rule-probe self-test,
# untracked-file warning, existing-file filter, and grep + comment/escape-hatch
# scanning. Sourced, not run. Must stay bash 3.2 + BSD/GNU portable.

# pattern_verify_probes → asserts every PATTERNS[i] matches PROBES[i] in the
# caller's parallel arrays. Returns 1 if any rule misses its own probe.
pattern_verify_probes() {
  local i failed=0
  for i in "${!PATTERNS[@]}"; do
    if grep -qE -- "${PATTERNS[$i]}" <<<"${PROBES[$i]}"; then
      echo "  ok   rule $i flags: ${PROBES[$i]}"
    else
      echo "  FAIL rule $i does not match its own probe: ${PROBES[$i]}" >&2
      failed=1
    fi
  done
  return "$failed"
}

# pattern_warn_untracked LABEL PATHSPEC... → notes untracked files under
# PATHSPEC... so a freshly created file is not mistaken for a clean scan.
pattern_warn_untracked() {
  local label="$1"
  shift
  local untracked
  untracked="$(git ls-files --others --exclude-standard -- "$@")"
  if [ -n "$untracked" ]; then
    echo "note: untracked ${label} are NOT scanned (git add -N to include them):"
    printf '%s\n' "$untracked" | sed 's/^/  /'
  fi
}

# pattern_filter_present → reads newline-separated file paths on stdin and
# populates the PATTERN_PRESENT array with those currently on disk.
pattern_filter_present() {
  PATTERN_PRESENT=()
  local f
  while IFS= read -r f; do
    if [ -f "$f" ]; then PATTERN_PRESENT+=("$f"); fi
  done
}

# pattern_scan_rule INDEX PATTERN COMMENT_RE MARKER FILE... → prints matching
# `file:line:body` hits after dropping whole-line comments (COMMENT_RE) and
# lines carrying MARKER. Exits 1 on invalid regex (grep exit > 1).
pattern_scan_rule() {
  local index="$1" pattern="$2" comment_re="$3" marker="$4"
  shift 4
  local status=0 hits=""
  hits="$(grep -nHE -- "$pattern" "$@")" || status=$?
  if [ "$status" -gt 1 ]; then
    echo "error: rule $index is not a valid regex (grep exit $status): $pattern" >&2
    exit 1
  fi
  [ -n "$hits" ] || return 0
  printf '%s\n' "$hits" | awk -v marker="$marker" -v comment_re="$comment_re" '
    { body = $0; sub(/^[^:]*:[0-9]+:/, "", body) }
    index(body, marker) > 0 { next }
    body ~ comment_re { next }
    { print }
  '
}
