#!/bin/bash
# Lint and dead-code suppression hygiene.
#
# Every `swiftlint:disable` and `periphery:ignore` directive in tracked Swift
# sources must stay narrow and self-documenting:
#   - No blanket `swiftlint:disable[:next|:this] all`.
#   - Every `swiftlint:disable` carries a reason: either `- <reason>` on the
#     same line or a comment line immediately above it.
#   - Every block `swiftlint:disable <rule>` (without `:next`/`:this`) has a
#     matching `swiftlint:enable` in the same file, unless it is a file-level
#     rule (`file_length`, `type_body_length`, `final_test_case`).
#   - No `periphery:ignore:all` outside generated files (`DesignTokens.swift`).
#   - Every `periphery:ignore` carries `- <reason>` on the same line.
#
# Usage:
#   check-suppressions.sh               every tracked Swift file
#   check-suppressions.sh --self-test   the scan against known inputs
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

scan() {
  python3 - "$@" <<'PY'
import re
import sys

FILE_LEVEL_RULES = {"file_length", "type_body_length", "final_test_case"}
GENERATED_IGNORE_ALL = {"App/BlurtiOS/BlurtDesign/DesignTokens.swift"}

disable_re = re.compile(r"//\s*swiftlint:disable(?::(next|this))?\s+([^\n]+)")
enable_re = re.compile(r"//\s*swiftlint:enable\s+([^\n]+)")
periphery_re = re.compile(r"//\s*periphery:ignore(?::(all))?(.*)")

issues = []

for path in sys.argv[1:]:
    try:
        lines = open(path, encoding="utf-8").read().splitlines()
    except OSError:
        continue

    open_blocks = []  # list of (lineno, rules_set)
    for idx, line in enumerate(lines):
        lineno = idx + 1
        stripped = line.strip()
        if stripped.startswith("///"):
            continue

        m = disable_re.search(line)
        if m:
            modifier = m.group(1)  # None, 'next', or 'this'
            rest = m.group(2).strip()
            rules_part, sep, reason = rest.partition(" - ")
            rules = [r for r in rules_part.split() if r and not r.startswith("//")]
            if "all" in rules:
                issues.append(f"{path}:{lineno}: blanket `swiftlint:disable all` is forbidden; name specific rules")
            prev = lines[idx - 1].strip() if idx > 0 else ""
            if not (sep and reason.strip()) and not prev.startswith("//"):
                issues.append(f"{path}:{lineno}: `swiftlint:disable` must include `- <reason>` or a comment above it")
            if modifier is None:
                non_file = set(rules) - FILE_LEVEL_RULES - {"all"}
                if non_file:
                    open_blocks.append((lineno, non_file))

        em = enable_re.search(line)
        if em:
            enabled = set(em.group(1).partition(" - ")[0].split())
            remaining = []
            for start_line, rules_set in open_blocks:
                left = rules_set - enabled
                if left:
                    remaining.append((start_line, left))
            open_blocks = remaining

        pm = periphery_re.search(line)
        if pm:
            is_all = pm.group(1) == "all"
            tail = pm.group(2).strip()
            if is_all:
                if path not in GENERATED_IGNORE_ALL:
                    issues.append(f"{path}:{lineno}: `periphery:ignore:all` is allowed only in generated files")
            elif not re.match(r"^-\s+\S", tail):
                issues.append(f"{path}:{lineno}: `periphery:ignore` must include `- <reason>`")

    for start_line, rules_set in open_blocks:
        joined = ", ".join(sorted(rules_set))
        issues.append(f"{path}:{start_line}: block `swiftlint:disable {joined}` has no matching `swiftlint:enable`")

for issue in issues:
    print(f"error: {issue}", file=sys.stderr)
sys.exit(1 if issues else 0)
PY
}

self_test() {
  local dir failed=0 got
  dir="$(mktemp -d "${TMPDIR:-/tmp}/check-suppressions.XXXXXX")"
  # shellcheck disable=SC2064 # expand now: $dir is local
  trap "rm -rf '$dir'" RETURN

  cat >"$dir/Good.swift" <<'SWIFT'
// Explain why the rule is disabled here.
// swiftlint:disable:next force_cast
let a = x as! Int
let b = y  // swiftlint:disable:this legacy_objc_type - bridged NSString API
// Explain block disable.
// swiftlint:disable unneeded_escaping
func f(_ h: @escaping () -> Void) {}
// swiftlint:enable unneeded_escaping
// periphery:ignore - used by the iOS app.
public func helper() {}
SWIFT
  if scan "$dir/Good.swift"; then
    echo "  ok   clean suppressions pass"
  else
    echo "  FAIL clean suppressions were flagged" >&2
    failed=1
  fi

  cat >"$dir/Bad.swift" <<'SWIFT'
// swiftlint:disable:next all - blanket
let a = 1
// swiftlint:disable:next force_cast
let b = x as! Int
// Explain unclosed block.
// swiftlint:disable unneeded_escaping
func f(_ h: @escaping () -> Void) {}
// periphery:ignore:all
// periphery:ignore
public func g() {}
SWIFT
  got="$(scan "$dir/Bad.swift" 2>&1 || true)"
  for needle in "blanket" "must include \`- <reason>\`" "no matching \`swiftlint:enable\`" "allowed only in generated files" "\`periphery:ignore\` must include"; do
    if grep -qF -- "$needle" <<<"$got"; then
      echo "  ok   flags: $needle"
    else
      echo "  FAIL missed: $needle" >&2
      failed=1
    fi
  done
  return "$failed"
}

if [ "${1:-}" = "--self-test" ]; then
  self_test
  exit $?
fi

files=()
while IFS= read -r f; do
  if [ -f "$f" ]; then files+=("$f"); fi
done < <(git ls-files -- 'Sources/*.swift' 'Tests/*.swift' 'App/*.swift')
[ "${#files[@]}" -gt 0 ] || exit 0

scan "${files[@]}"
echo "lint and dead-code suppressions are narrow and documented (${#files[@]} Swift files)"
