#!/bin/bash
# The SwiftLint, swift-format and compiler rules that cost CI runs, checked
# without any of them.
#
# Neither linter has a build the web sandbox can fetch, and the engine doesn't
# build off macOS, so a violation of one of these surfaced only on CI, ~21
# minutes after the push — and once #392 turned on every opt-in rule, a
# single-line fix-up commit per rule became the most common follow-up after the
# size budgets (check-swift-size.sh). Each rule below is one a recent PR spent a
# run on, and is narrow enough to match by text with no false positive in the
# tree:
#
#   modifier_order   `public nonisolated` → `nonisolated public` (#422). Only the
#                    five classic access levels: SwiftLint accepts
#                    `package nonisolated`, which BlurtDesign spells throughout.
#   no_empty_block   `{}` or `{ }` as a closure or function body (#414). A type's
#                    empty body (`struct Boom: Error {}`) is allowed. The fix is a
#                    line comment inside — not a block comment, which:
#   NoBlockComments  swift-format rejects `/* … */` in code (#414). Doc comments
#                    that mention a glob (`key/*`) are comments, not code.
#   catch-where      swift-format lays a patternless `catch where` out with two
#                    spaces, `catch  where` (#425), and its lint fails one.
#   redundant_self   `guard let self, self.x` / `if let self, self.x` (#559), when
#                    the innermost closure around it is the one capturing
#                    `[weak self]`. A nested closure with no capture list of its
#                    own (`Task { @MainActor in`) needs the `self.`, and passes.
#   MemberImportVisibility (Sources/ and Tests/, the SwiftPM targets built with
#                    it): `withLock` or `Mutex<` without importing
#                    Synchronization (#570; Foundation or os counts for
#                    `withLock` only where the file names an NSLock or
#                    OSAllocatedUnfairLock), `DispatchQueue`/`Source`/`Time`
#                    without Dispatch or Foundation, `Logger(` or
#                    `OSAllocatedUnfairLock` without os, `NotificationCenter` or
#                    `NSObjectProtocol` without Foundation. Attributed
#                    (`@preconcurrency`, `@testable`) and access-level imports
#                    count, as do the re-exporting AppKit, UIKit, Cocoa and OSLog.
#   private-in-sibling  a `private`/`fileprivate` member of X.swift used bare or
#                    through `self.`/`Self.` in a split-off X+Y.swift (#570),
#                    which can't see it. Names the sibling declares itself (a
#                    member, local, parameter or enum case) and overloads X.swift
#                    also declares non-private are skipped. Given X.swift alone,
#                    it checks every X+*.swift beside it.
#
# Comments and string literals are stripped before matching, so prose and JSON
# fixtures ("{}") don't count. The rules that text can't see —
# variable_shadowing, one_declaration_per_file, type_contents_order,
# multiline_function_chains, redeclaration and the rest of
# MemberImportVisibility — are listed in AGENTS.md › "Rules that cost a CI run"
# instead.
#
# Usage:
#   check-swift-lint-lite.sh               every tracked Swift file SwiftLint lints
#   check-swift-lint-lite.sh FILE...       just these (the PostToolUse hook's mode)
#   check-swift-lint-lite.sh --self-test   the rules against known inputs
#
# Exit 1 on any finding.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# SwiftLint's `included` paths, shared with check-swift-size.sh (whose self-test
# pins the list to .swiftlint.yml).
# shellcheck source=scripts/swiftlint-lib.sh
source "$REPO_ROOT/scripts/swiftlint-lib.sh"
INCLUDED=("${SWIFTLINT_INCLUDED[@]}")

# Prints "path:line: rule: message" per finding; exit 1 if any.
scan() {
  LINT_LITE_ROOT="${LINT_LITE_ROOT:-$REPO_ROOT}" python3 - "$@" <<'PY'
import glob
import os
import re
import sys

RULES = [
    (
        "modifier_order",
        re.compile(r"\b(public|private|fileprivate|internal|open)(\(set\))?\s+nonisolated\b"),
        "put `nonisolated` before the access level (`nonisolated public let`)",
    ),
    (
        "no_empty_block",
        re.compile(
            r"(?:[:(,=]|\)|->\s*[\w.?!\[\]<>]+|\b(?:else|do|defer|catch))\s*\{\s*\}"
            r"|\{\s*\w+(?:\s*,\s*\w+)*\s+in\s*\}"
        ),
        "an empty block: put a `// line comment` inside saying why it does nothing",
    ),
    (
        "NoBlockComments",
        re.compile(r"/\*"),
        "swift-format rejects block comments: use `//` lines",
    ),
    (
        "catch-where",
        re.compile(r"\bcatch where\b"),
        "swift-format spells a patternless catch-where with two spaces: `catch  where`",
    ),
]


def code_lines(text):
    """Yield (line number, code) with strings blanked and `//` comments removed.

    A `/*` is kept in the code so NoBlockComments can see it; the rest of a block
    comment is dropped.
    """
    in_block = False
    in_multi = False
    for number, raw in enumerate(text.split("\n"), 1):
        code = []
        i = 0
        n = len(raw)
        while i < n:
            if in_block:
                end = raw.find("*/", i)
                if end < 0:
                    i = n
                    break
                i = end + 2
                in_block = False
                continue
            if in_multi:
                end = raw.find('"""', i)
                if end < 0:
                    i = n
                    break
                i = end + 3
                in_multi = False
                code.append('""')
                continue
            if raw.startswith("//", i):
                break
            if raw.startswith("/*", i):
                code.append("/*")
                in_block = True
                i += 2
                continue
            if raw.startswith('"""', i):
                in_multi = True
                i += 3
                continue
            if raw[i] == '"':
                j = i + 1
                while j < n and raw[j] != '"':
                    j += 2 if raw[j] == "\\" else 1
                code.append('""')
                i = j + 1
                continue
            code.append(raw[i])
            i += 1
        yield number, "".join(code)


def read_code(path):
    """The file's code lines as a list of (number, code), or None if unreadable."""
    try:
        with open(path, encoding="utf-8") as handle:
            return list(code_lines(handle.read()))
    except OSError:
        return None  # a tracked file deleted from the working tree


# --- redundant_self: `guard let self, self.x` in the closure that captures
# `[weak self]`. In a nested closure with no capture list of its own, implicit
# self isn't allowed and the `self.` is required (two such guards compile and
# lint clean today), so the guard counts only when the innermost enclosing
# closure is the `[weak self]` one; control-flow and declaration braces between
# them are walked through.
UNWRAP_SELF = re.compile(r"\b(?:guard|if|while)\s+let\s+self\s*(?:=\s*self\s*)?,\s*self\.")
BLOCK_HEAD = re.compile(
    r"^(?:@\w+(?:\([^)]*\))?\s+)*"
    r"(?:(?:public|private|fileprivate|internal|package|open|static|class|final|"
    r"override|mutating|nonmutating|nonisolated|convenience|required|lazy)"
    r"(?:\([^)]*\))?\s+)*"
    r"(?:if|else|guard|while|for|switch|do|catch|defer|repeat|func|init|deinit|"
    r"get|set|willSet|didSet|struct|class|enum|extension|actor|protocol|subscript|"
    r"var|let)\b"
)
CAPTURE_LIST = re.compile(r"\s*\[([^\]]*)\]")


def brace_kind(before, after):
    """'weak' for a closure capturing [weak self], 'closure', or 'block'."""
    capture = CAPTURE_LIST.match(after)
    if capture:
        return "weak" if re.search(r"\bweak\s+self\b", capture.group(1)) else "closure"
    head = before.rstrip()
    if not head or head[-1] in "(,=:[" or re.search(r"\bin$", head):
        return "closure"
    head = head.lstrip().lstrip("}").lstrip()
    match = BLOCK_HEAD.match(head)
    if not match:
        return "closure"
    if match.group(0).split()[-1] in ("var", "let") and "=" in head:
        return "closure"  # `let x = items.map {`, not a computed property
    return "block"


def redundant_self(lines):
    stack = []
    for number, code in lines:
        hit = UNWRAP_SELF.search(code)
        for i, char in enumerate(code):
            if hit and i == hit.start():
                kind = next((k for k in reversed(stack) if k != "block"), None)
                if kind == "weak":
                    yield number, code
            if char == "{":
                stack.append(brace_kind(code[:i], code[i + 1 :]))
            elif char == "}" and stack:
                stack.pop()


# --- MemberImportVisibility: the engine's SwiftPM targets (Sources/, Tests/)
# build with it, so a file uses only what its own imports provide. Each row is
# a use, the message, and every import that supplies it — the module itself,
# or one that re-exports it (AppKit, UIKit and Cocoa re-export Foundation, and
# Foundation re-exports Dispatch; OSLog re-exports os). `withLock` is also
# NSLock's (Foundation) and OSAllocatedUnfairLock's (os), but only when the file
# names one of those types does an import of Foundation or os count for it: a
# split-off file usually imports Foundation for something else, and its
# `state.withLock` is a `Mutex` declared in the main file (#570).
FOUNDATION = {"Foundation", "AppKit", "UIKit", "Cocoa"}
OTHER_LOCKS = re.compile(r"\b(?:NSLock|NSRecursiveLock|NSConditionLock|NSCondition|OSAllocatedUnfairLock)\b")
IMPORT_ROWS = [
    (re.compile(r"\.withLock\s*\{"), "`withLock` needs `import Synchronization`", {"Synchronization"}),
    (re.compile(r"\bMutex\s*<"), "`Mutex` needs `import Synchronization`", {"Synchronization"}),
    (re.compile(r"\bDispatch(?:Queue|Source|Time)\b"), "Dispatch types need `import Dispatch`",
     {"Dispatch"} | FOUNDATION),
    (re.compile(r"\bLogger\(|\bOSAllocatedUnfairLock\b"), "`Logger`/`OSAllocatedUnfairLock` need `import os`",
     {"os", "OSLog"}),
    (re.compile(r"\bNotificationCenter\b"), "`NotificationCenter` needs `import Foundation`", FOUNDATION),
    (re.compile(r"\bNSObjectProtocol\b"), "`NSObjectProtocol` needs `import Foundation`",
     {"ObjectiveC"} | FOUNDATION),
]
IMPORT = re.compile(
    r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*"
    r"(?:(?:public|package|internal|fileprivate|private)\s+)?import\s+"
    r"(?:(?:struct|class|enum|protocol|func|var|let|typealias)\s+)?(\w+)"
)
ROOT = os.path.realpath(os.environ["LINT_LITE_ROOT"])


def strict_target(path):
    rel = os.path.relpath(os.path.realpath(path), ROOT)
    return rel.startswith(("Sources" + os.sep, "Tests" + os.sep))


def member_imports(lines):
    imported = {m.group(1) for _, code in lines for m in [IMPORT.match(code)] if m}
    other_locks = any(OTHER_LOCKS.search(code) for _, code in lines)
    for pattern, message, providers in IMPORT_ROWS:
        if other_locks and "Synchronization" in providers:
            providers = providers | {"os", "OSLog"} | FOUNDATION
        if imported & providers:
            continue
        for number, code in lines:
            if not IMPORT.match(code) and pattern.search(code):
                yield number, code, message
                break  # one finding per missing import


# --- A `private`/`fileprivate` member of X.swift read from a sibling
# X+Y.swift, where it is invisible. Only bare and `self.`/`Self.` uses count —
# `.name` after another receiver, an implicit `.case` and an argument label
# don't — and a name is skipped when the sibling declares it itself (a member,
# local, parameter or enum case) or X.swift also declares a non-private `func`
# of that name (an overload).
PRIVATE_DECL = re.compile(
    r"\b(?:private|fileprivate)\s+"
    r"(?:(?:static|class|final|lazy|weak|unowned|override|mutating|nonmutating|"
    r"nonisolated|indirect|@\w+)\s+)*"
    r"(?:let|var|func|struct|enum|class|actor|typealias|protocol)\s+`?(\w+)"
)
DECL = re.compile(r"\b(?:let|var|func|struct|enum|class|actor|typealias|protocol|associatedtype)\s+`?(\w+)")
TYPED = re.compile(r"\b(\w+)\s*:\s*(?:[A-Z@(\[]|inout\b|some\b|any\b)")
CLOSURE_PARAMS = re.compile(r"\{\s*(?:\[[^\]]*\]\s*)?\(?\s*(\w+(?:\s*,\s*\w+)*)\s*\)?\s+in\b")
CASE_LINE = re.compile(r"^\s*(?:indirect\s+)?case\s+(?!let\b|var\b)([a-z]\w*.*)$")


def declared(lines):
    names = set()
    for _, code in lines:
        names.update(DECL.findall(code))
        names.update(TYPED.findall(code))
        for group in CLOSURE_PARAMS.findall(code):
            names.update(n.strip() for n in group.split(","))
        case = CASE_LINE.match(code)
        if case:
            names.update(re.findall(r"(?:^|,)\s*(\w+)", re.sub(r"\([^)]*\)", "", case.group(1))))
    return names


def private_names(lines):
    private, public_funcs = set(), set()
    for _, code in lines:
        private.update(PRIVATE_DECL.findall(code))
        if not re.search(r"\b(?:private|fileprivate)\s", code):
            public_funcs.update(re.findall(r"\bfunc\s+`?(\w+)", code))
    return private - public_funcs


def sibling_privates(main, sibling, main_lines, sibling_lines):
    names = private_names(main_lines) - declared(sibling_lines)
    if not names:
        return
    use = re.compile(
        r"(?:(?<![\w.])|\b(?:self|Self)\.)(" + "|".join(map(re.escape, sorted(names))) + r")\b(?!\s*:(?!:))"
    )
    for number, code in sibling_lines:
        hit = use.search(code)
        if hit:
            name = hit.group(1)
            yield number, code, f"`{name}` is private in {os.path.basename(main)}: make it internal"


def sibling_pairs(path):
    """(main, sibling) pairs this file takes part in, as X.swift or X+Y.swift."""
    folder, name = os.path.split(path)
    stem = name[: -len(".swift")]
    if "+" in stem:
        main = os.path.join(folder, stem.split("+", 1)[0] + ".swift")
        if os.path.isfile(main):
            yield main, path
    else:
        for sibling in sorted(glob.glob(os.path.join(glob.escape(folder or "."), glob.escape(stem) + "+*.swift"))):
            yield path, os.path.join(folder, os.path.basename(sibling))


findings = []
cache = {}


def lines_of(path):
    if path not in cache:
        cache[path] = read_code(path)
    return cache[path]


for path in sys.argv[1:]:
    lines = lines_of(path)
    if lines is None:
        continue
    for number, code in lines:
        for rule, pattern, message in RULES:
            if pattern.search(code):
                findings.append((path, number, rule, message, code))
    for number, code in redundant_self(lines):
        findings.append((path, number, "redundant_self",
                         "drop the `self.` after `let self,`: implicit self is allowed here", code))
    if strict_target(path):
        for number, code, message in member_imports(lines):
            findings.append((path, number, "MemberImportVisibility", message, code))
    for main, sibling in sibling_pairs(path):
        main_lines, sibling_lines = lines_of(main), lines_of(sibling)
        if main_lines is None or sibling_lines is None:
            continue
        for number, code, message in sibling_privates(main, sibling, main_lines, sibling_lines):
            findings.append((sibling, number, "private-in-sibling", message, code))

seen = set()
for path, number, rule, message, code in findings:
    if (path, number, rule) in seen:
        continue  # X.swift and X+Y.swift both given report a sibling once
    seen.add((path, number, rule))
    print(f"{path}:{number}: {rule}: {message}")
    print(f"    {code.strip()}")
sys.exit(1 if findings else 0)
PY
}

# Reads `match|text` / `clean|text` lines on stdin: each text must (or must not)
# appear in the findings given as $1. Returns 1 on any miss.
expect_findings() {
  local findings="$1" want line failed=0
  while IFS='|' read -r want line; do
    if [ "$want" = match ] && grep -qF -- "$line" <<<"$findings"; then
      echo "  ok   flags $line"
    elif [ "$want" = clean ] && ! grep -qF -- "$line" <<<"$findings"; then
      echo "  ok   passes $line"
    else
      echo "  FAIL expected $want: $line" >&2
      failed=1
    fi
  done
  return "$failed"
}

self_test() {
  local dir failed=0
  dir="$(mktemp -d "${TMPDIR:-/tmp}/swift-lint-lite.XXXXXX")"
  # shellcheck disable=SC2064 # expand now: $dir is local
  trap "rm -rf '$dir'" RETURN

  cat >"$dir/Clean.swift" <<'SWIFT'
/// Mentions `key/*` tokens and an empty `{}` in prose.
struct Boom: Error {}
enum Namespace {}
package nonisolated static let accent = 1
nonisolated public let turns = 2
let json = "{}"
let fixture = """
  /* not a comment */ { }
  """
func work() {
  do {
    try run()
  } catch  where error.isAbandonment {
    // A cancellation: nothing to report.
  }
  let step = {
    // No defaults to clear in a test.
  }
  let onLevel = { [weak self] level in
    guard let self else { return }
    self.level = level
    Task { @MainActor in
      guard let self, self.active == generation else { return }
    }
    MainActor.assumeIsolated {
      if level > 0 {
        guard let self, self.active == generation else { return }
      }
    }
  }
}
SWIFT
  if scan "$dir/Clean.swift" >/dev/null; then
    echo "  ok   a clean file passes (prose, strings, type bodies, package nonisolated, nested self guards)"
  else
    echo "  FAIL a clean file was flagged:" >&2
    scan "$dir/Clean.swift" | sed 's/^/         /' >&2 || true
    failed=1
  fi

  local rule line
  while IFS='|' read -r rule line; do
    printf '%s\n' "$line" >"$dir/Bad.swift"
    # Captured first: under pipefail, scan's exit 1 would fail a `scan | grep` pipe.
    if grep -q ": $rule: " <<<"$(scan "$dir/Bad.swift" || true)"; then
      echo "  ok   $rule: $line"
    else
      echo "  FAIL $rule missed: $line" >&2
      failed=1
    fi
  done <<'CASES'
modifier_order|  public nonisolated let turns: AsyncStream<Int>
modifier_order|  private(set) nonisolated var count = 0
no_empty_block|    clearSettings: {},
no_empty_block|  func noop() { }
no_empty_block|  init() {}
no_empty_block|  func value() -> Int? {}
no_empty_block|    } catch {}
no_empty_block|    items.forEach { _ in }
NoBlockComments|      clearSettings: { /* nothing */ },
catch-where|    } catch where !error.isAbandonment {
redundant_self|    run { [weak self] in guard let self, self.focusReturnSucceeded else { return } }
redundant_self|    run { [weak self, box] in if let self, self.ready { start() } }
CASES

  # The cross-file rules: imports in the engine's SwiftPM targets, and private
  # members read from a split-off sibling.
  local LINT_LITE_ROOT="$dir"
  mkdir -p "$dir/Sources/Mod" "$dir/App"
  cat >"$dir/Sources/Mod/Recorder.swift" <<'SWIFT'
import Synchronization

final class Recorder {
  private struct Guarded {}
  private var activeRecorder: Recorder?
  private func tick() {}
  func perform(_ actions: [Int]) {}
  private func perform(_ action: Int) {}
  private(set) var count = 0
  let state = Mutex(0)
}
SWIFT
  cat >"$dir/Sources/Mod/Recorder+Watch.swift" <<'SWIFT'
@preconcurrency internal import Foundation

extension Recorder {
  func watch(tick: Int) {
    _ = self.activeRecorder
    let bad: Guarded? = nil
    state.withLock { $0 += tick }
    let observer: NSObjectProtocol = NotificationCenter.default.addObserver(forName: nil, object: nil, queue: nil) { _ in
      // Unused.
    }
    perform([count])
    _ = other.activeRecorder
  }
}
SWIFT
  cat >"$dir/Sources/Mod/Fine.swift" <<'SWIFT'
@preconcurrency import Dispatch
public import os
@testable import Synchronization

let lock = OSAllocatedUnfairLock()
let logger = Logger(subsystem: "", category: "")
let queue = DispatchQueue(label: "")
let mutex = Mutex(0)
func go() { mutex.withLock { $0 += 1 } }
SWIFT
  printf '%s\n' 'let queue = DispatchQueue(label: "")' >"$dir/App/AppFile.swift"
  local findings
  findings="$(scan "$dir/Sources/Mod/Recorder.swift" "$dir/Sources/Mod/Recorder+Watch.swift" "$dir/Sources/Mod/Fine.swift" "$dir/App/AppFile.swift" || true)"
  expect_findings "$findings" <<'CASES' || failed=1
match|Recorder+Watch.swift:5: private-in-sibling: `activeRecorder`
match|Recorder+Watch.swift:6: private-in-sibling: `Guarded`
clean|Recorder+Watch.swift:4:
clean|Recorder+Watch.swift:11:
clean|Recorder+Watch.swift:12:
match|Recorder+Watch.swift:7: MemberImportVisibility: `withLock`
clean|NotificationCenter
clean|NSObjectProtocol
clean|Fine.swift
clean|AppFile.swift
CASES
  printf '%s\n' 'import Foundation' 'let lock = NSLock()' 'func go() { lock.withLock { 1 } }' 'let t = DispatchTime.now()' >"$dir/Sources/Mod/Locks.swift"
  printf '%s\n' 'import Synchronization' 'let q = DispatchQueue(label: "")' 'let n = NotificationCenter.default' >"$dir/Sources/Mod/Missing.swift"
  findings="$(scan "$dir/Sources/Mod/Locks.swift" "$dir/Sources/Mod/Missing.swift" || true)"
  expect_findings "$findings" <<'CASES' || failed=1
clean|Locks.swift:3: MemberImportVisibility
clean|Locks.swift:4: MemberImportVisibility
match|Missing.swift:2: MemberImportVisibility: Dispatch types
match|Missing.swift:3: MemberImportVisibility: `NotificationCenter`
CASES
  return "$failed"
}

case "${1:-}" in
  --self-test) self_test ;;
  "")
    # Every tracked file SwiftLint lints. xargs, not an array: one scan per batch.
    cd "$REPO_ROOT"
    if git ls-files -z -- "${INCLUDED[@]/%//*.swift}" | xargs -0 bash "$0" --scan; then
      echo "no lint-lite findings (modifier_order, no_empty_block, NoBlockComments, catch-where," \
        "redundant_self, MemberImportVisibility, private-in-sibling)"
    else
      exit 1
    fi
    ;;
  --scan)
    shift
    scan "$@"
    ;;
  *)
    scan "$@" || {
      echo "       SwiftLint, swift-format or the compiler would fail CI on these; fix them before pushing." >&2
      exit 1
    }
    ;;
esac
