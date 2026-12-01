#!/bin/bash
# The mechanical half of AGENTS.md's "Settled decisions — don't reintroduce these".
#
# Every entry in that table was tried the other way and reverted, and until now
# each one was enforced only by a reader remembering it: the table is prose, and
# `.claude/skills/project-guardrails` is the same prose compressed. That is
# enforcement exactly as long as attention holds — and the failure mode is a
# reviewer nodding through the one line that re-adds `AVAudioEngine` capture or
# an `LSUIElement` key.
#
# This file carries the subset of that table a regex can decide. It is not the
# whole table and cannot be: some entries are structural (the SPM-dependency
# guard parses project.yml's `packages:` block, so it stays in check.sh), and
# some are genuinely undecidable from a grep — the "no filler-word clause" rule
# is about the *transcription prompt*, while `CleanupInstruction`'s rewrite
# instruction legitimately names filler sounds, and no pattern separates
# those two without also flagging the correct one. A rule that fires on correct
# code gets routed around, so those stay prose and stay in review.
#
# Shape is deliberately `check-portability.sh`'s: parallel pattern/advice arrays,
# a per-rule probe asserted by `--self-test`, and an escape hatch. The two gates
# answer the same kind of question — "does this tree contain a construct we
# decided against?" — so they should be read and extended the same way.
#
# Escape hatch: end the line with `// invariant-ok: <reason>` (or `# invariant-ok:`
# in yml/plist) when a flagged line is genuinely intended. Whole-line comments are
# skipped, so prose *about* a settled decision — which the sources carry a lot of,
# since each one documents why it is what it is — doesn't trip the gate.
#
# Every rule is also pinned to the prose it enforces, in both AGENTS.md's table
# and the guardrails skill: `--self-test` fails if either row goes missing. The
# rows move — PR #132 rewrote the `config.prompt` and language entries, and the
# prompt rule later inverted when `stt_prompt` replaced `conversation_context` — and a
# rule outliving its row is the one failure this file cannot survive. It would
# still fire, still cite AGENTS.md, and still sound authoritative while enforcing
# a decision the project had reversed, which is strictly worse than the prose it
# replaced: prose that no longer reflects the design gets read and ignored, a
# gate that no longer reflects the design blocks the change that reflects it.
# Pinning both files also makes CLAUDE.md's "keep the two in agreement" — until
# now enforced by nobody — cost one grep.
#
# Adding a rule: put the pattern, the scope, the advice, a known-bad probe, and
# the two anchors at the SAME index in the six arrays. The self-test and the
# length assertion below are what keep a half-added rule from looking like a
# clean tree.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

# The prose each rule answers to. Anchors are matched against these.
GUIDE="AGENTS.md"
GUARDRAILS=".claude/skills/project-guardrails/SKILL.md"

# Scopes are git pathspecs, word-split at use. They are load-bearing, not
# decoration: most of these terms appear legitimately somewhere in the repo, and
# the scope is what separates "the engine sends this field" from "a test asserts
# it is absent". `language_code` is the clearest case — `KeytermsWireTests`
# contains `#expect(object.keys.contains("language_code") == false)`, which is
# the invariant being *enforced*, so the rule looks at Sources/ only.
#
# The generated Xcode project is excluded everywhere: it is derived from
# project.yml (check.sh fails on drift), so scanning it would report every
# finding twice and invite a fix in the file that gets overwritten.
#
# Scopes name file *types*, not just directories, because these rules are about
# code and a directory holds more than code. `Sources` was all Swift until
# PR #137 moved BLURTENGINE.md to Sources/BlurtEngine/README.md — a document
# whose job is to explain these very decisions ("Do not replace this with a
# long-lived AVAudioEngine/installTap graph"). Prose about a rule is not a
# violation of it, and the whole-line-comment filter below can't help: a
# Markdown paragraph isn't a comment in any language grep knows. Restricting to
# code extensions also keeps the app scope off the .png and .m4a resources it
# was otherwise grepping byte by byte.
ENGINE="Sources/*.swift"
# The app scope is `App/`, not `App/Blurt/`: there is a second app spec now
# (the iOS app), and a scope pinned to one app silently stops covering the
# next one.
APP="App/*.swift App/*.yml App/*.plist :!App/BlurtiOS/BlurtiOSTests"
TESTS="Tests/*.swift App/Blurt/BlurtUITests/*.swift App/BlurtiOS/BlurtiOSTests/*.swift"
# The keyboard extension and what it compiles or links — its own sources,
# BlurtDesign, and BlurtiOSCore: iOS lets no keyboard use the microphone, and the
# design keeps every audio type out of it, so an import there is a decision
# being reversed by accident.
KEYBOARD="App/BlurtiOS/BlurtKeyboard/*.swift App/BlurtiOS/BlurtDesign/*.swift App/BlurtiOS/BlurtiOSCore/*.swift"
# Every iPhone target, tests included: the App Group is handed to whatever
# reads it (`SharedStore`, `.live` at the composition roots, a scratch suite per
# test), and `BlurtiOSTests` run in parallel on that. A mutable static the tests
# could swap is the override that held them serial, back by another name.
IPHONE="App/BlurtiOS/*.swift"
# Where a test run's retry policy can be set: the test plans, the app specs that
# generate the schemes, and the scripts and workflows that call xcodebuild —
# not this file, whose pattern and probe spell the very keys it forbids.
# #465 removed the Mac UI suite's retryOnFailure after it had hidden the flakes
# #451 fixed; a retry turns a flaky test green and leaves its cause in place.
TEST_RUNNERS="*.xctestplan App/*.yml scripts/*.sh .github/workflows/*.yml :!scripts/check-invariants.sh"
# The accessibility audits' issue handlers: the one place an audit finding can be
# excused. Excusing system UI by element type stays allowed; excusing Blurt's own
# element by its label is how #445 hid two real clipping bugs (#465 fixed both).
AUDITS="App/*AccessibilityAudit*.swift"
# The client-side-LLM rule's one carve-out: the SDK's LLM Gateway client
# (Sources/AssemblyAI/Gateway/GatewayChatClient.swift), the one file that holds
# the gateway's URL. Every engine client that talks to an LLM — read-aloud's
# (TTS/ReadAloudLLM.swift), the file-transcript transforms'
# (STT/TranscriptTransform.swift), the Rewrite Selection key's
# (Rewrite/SelectionRewriter.swift), the Compose From Instructions key's
# (Rewrite/MessageComposer.swift) and the Control Your Mac key's
# (Command/VoiceCommandPlanner.swift) — sends through the engine's provider-
# neutral GatewayConnection, so none of them names the gateway. The rule is
# about *dictation* cleanup staying on the dictation request; none of those is
# in the dictation path. Keep it that way rather than adding a second
# exemption: a gateway URL anywhere else still fails.
NOT_LLM_GATEWAY_CLIENT=":!Sources/AssemblyAI/Gateway/GatewayChatClient.swift"
# The socket rule's one carve-out: the main window's Record button, which
# streams a meeting or call to AssemblyAI's realtime API so its words appear as
# they're spoken. It never carries a dictation — dictation stays one HTTP
# request answered with one final transcript — so that client, that one file,
# is excluded; a socket anywhere else still fails.
NOT_REALTIME_RECORDING=":!Sources/AssemblyAI/Realtime/RealtimeTranscriber.swift"
# The buffered-route rule's one carve-out: the over-cap fallback, which sends a
# recording the streaming route refused past its 120 s cap to /v1/transcribe
# whole. The copy it sends exists for that alone, so the route's path may appear
# in that file and nowhere else.
NOT_LIVE_CAP_FALLBACK=":!Sources/AssemblyAI/Dictation/DictationClient+LiveCapFallback.swift"

# Four parallel arrays rather than one delimited list, for the reason
# check-portability.sh gives: the patterns contain `|`, so splitting on it
# truncates a pattern mid-expression, and a truncated regex is a rule that
# silently never matches.
PATTERNS=(
  "AVAudioEngine|installTap"
  "URLSessionWebSocketTask|wss://"
  "StylerProtocol|LLMGateway|LemurClient|/lemur/|llm-gateway\\."
  "import Speech|import CoreML|SFSpeechRecognizer|MLModel"
  "\"language_codes?\""
  "\"conversation_context\""
  "\"prompt\""
  "SetUnicodeString"
  "LSUIElement"
  "import KeyboardShortcuts"
  "KeychainStore\\(service: *(HostIdentity\\.current\\.keychainService|\"blurt\")"
  "@available\\(\\*, *deprecated"
  "import AVFoundation|import AVFAudio|AVCaptureSession|AVAudioSession|AVAudioApplication|AudioQueueNewInput"
  "\"/?(v1/)?transcribe\""
  "nonisolated\\(unsafe\\)[a-z ]* static var|static var override\\b"
  "retryOnFailure|maximumTestRepetitions|retry-tests-on-failure|test-iterations"
  "element\\.label *==|contains\\(element\\.label\\)"
)
SCOPES=(
  "$ENGINE $APP"
  "$ENGINE $APP $NOT_REALTIME_RECORDING"
  "$ENGINE $APP $NOT_LLM_GATEWAY_CLIENT"
  "$ENGINE $APP"
  "$ENGINE"
  "$ENGINE"
  "$ENGINE"
  "$ENGINE $APP"
  "$APP"
  "$ENGINE $APP"
  "$TESTS"
  "$ENGINE $APP"
  "$KEYBOARD"
  "$ENGINE $APP $NOT_LIVE_CAP_FALLBACK"
  "$IPHONE"
  "$TEST_RUNNERS"
  "$AUDITS"
)
ADVICE=(
  "MicCapture builds a fresh AVCaptureSession recorder per capture — a long-lived engine goes stale on a device switch"
  "the dictation API returns the full text in one response; there is no streaming dictation, and the one socket is the Record button's live transcript (RealtimeTranscriber.swift; read-aloud's TTS is a streaming HTTP response)"
  "cleanup is the API's server-side rewrite via config.llm_instruction on the same /v1/transcribe/live call (the LLM clients are read-aloud's, ReadAloudLLM.swift, file transcripts', TranscriptTransform.swift, the rewrite key's, SelectionRewriter.swift, the compose key's, MessageComposer.swift, and the command key's, VoiceCommandPlanner.swift, all sending through the engine's GatewayConnection; the gateway URL lives only in the SDK's GatewayChatClient.swift)"
  "transcription is a remote AssemblyAI call — no on-device ASR/LLM, no model cache"
  "leave language to the model's own detection; setting the field takes that away"
  "config.conversation_context was replaced by config.stt_prompt (STTPrompt)"
  "config.prompt is config.stt_prompt's deprecated alias; a request carrying both is a 400 before the audio is read"
  "injection is always clipboard paste (save → write → ⌘V → settle → restore)"
  "Blurt is a Dock app first; the MenuBarExtra item is layered on, never depended on"
  "the trigger is a home-grown lone modifier (CGEventTap + DictationKeyGate)"
  "use an isolated service (see KeychainStoreTests) or InMemoryAPIKeyStore"
  "deleted types stay deleted — no deprecated re-exports"
  "the keyboard never hears anything: the app listens and transcribes, the keyboard inserts (KeyboardRelayInjector)"
  "dictation streams to /v1/transcribe/live; the buffered route is only the over-cap fallback's (DictationClient+LiveCapFallback.swift)"
  "the App Group is injected (SharedStore: .live at the composition roots, SharedStore.scratch() in a test) so BlurtiOSTests run in parallel; inject shared state rather than swapping a global"
  "no fallbacks: a test runs once and a failure is red — fix the flake rather than retrying it (#465)"
  "no fallbacks: fix the clipped or unreachable element rather than excusing it by its label (#445, #465)"
)

# One known-bad line per rule, same order. `--self-test` asserts each pattern
# matches its own probe: a rule that matches nothing is indistinguishable from a
# clean tree, and this table's whole job is to be right about a tree that has
# been clean since the day each decision was made.
PROBES=(
  "let engine = AVAudioEngine()"
  "let task = session.webSocketTask(with: url) as URLSessionWebSocketTask"
  "protocol StylerProtocol { func style(_ text: String) async throws -> String }"
  "import CoreML"
  "case languageCode = \"language_code\""
  "case conversationContext = \"conversation_context\""
  "case prompt = \"prompt\""
  "CGEventKeyboardSetUnicodeString(event, count, chars)"
  "    LSUIElement: true"
  "import KeyboardShortcuts"
  "let store = KeychainStore(service: HostIdentity.current.keychainService, account: \"AssemblyAIAPIKey\")"
  "@available(*, deprecated, renamed: \"NewName\")"
  "let session = AVCaptureSession()"
  "static let bufferedTranscribePath = \"v1/transcribe\""
  "  nonisolated(unsafe) static var override: UserDefaults?"
  "    \"testRepetitionMode\" : \"retryOnFailure\","
  "    let isConsentDisclosure = element.elementType == .staticText && consentDisclosures.contains(element.label)"
)

# A verbatim slice of the entry in AGENTS.md's "Settled decisions" list that each
# rule mechanizes — its "Don't:" line, which is the one part of an entry phrased
# to be quoted. Matched with grep -F inside that section only, so the pin is
# "the entry is still there", not the weaker "these words appear somewhere in the
# guide". The list was a table until its padding passed 120 KB; each "Don't:"
# stays on one line (prettier's proseWrap is preserve, and AGENTS.md says to keep
# it there), so a whole line is still safe to use as an anchor.
TABLE_ANCHORS=(
  "Use \`AVAudioEngine\` / \`installTap\` for capture"
  "Add streaming STT"
  "Add a client-side LLM cleanup pass"
  "Add local models or model downloads"
  "Pin transcription to English, or set a language at all"
  "Bring back \`config.conversation_context\`"
  "Send \`config.prompt\` alongside \`config.stt_prompt\`"
  "Add a keystroke-typing paste path or a length threshold"
  "Add \`LSUIElement\` or a menu-bar-**only** mode"
  "Add a \`KeyboardShortcuts\` package or a key+modifier chord"
  "Touch the real Keychain in tests"
  "Add backwards-compat shims for removed types"
  "Give the keyboard extension a microphone or any audio type"
  "Keep a copy of the recording for anything but the over-cap fallback"
  "Swap a global \`SharedStore\` in the iPhone tests, or run them serially"
  "Retry a failing test, or excuse an audit finding by name"
  "Retry a failing test, or excuse an audit finding by name"
)

# The same rule as the guardrails skill words it. Deliberately not the table's
# wording: the skill is prose the agent reads, so it says the same things
# differently, and a pin that assumed identical text would only be checking that
# someone had copy-pasted. These are shorter than the table anchors because the
# skill's lines wrap and grep works a line at a time.
SKILL_ANCHORS=(
  "No \`AVAudioEngine\` / \`installTap\` capture path."
  "No streaming STT."
  "No separate LLM cleanup pass."
  "No local models / model downloads."
  "Don't set a language — not a directive, and not \`config.language_codes\`."
  "There is no \`config.conversation_context\`."
  "Never send \`config.prompt\`."
  "Injection is always a clipboard paste"
  "no \`LSUIElement\`, no menu-bar-_only_ mode"
  "No \`KeyboardShortcuts\` package"
  "the real Keychain in tests"
  "Don't add backwards-compat shims for removed types."
  "The keyboard never hears anything."
  "One copy of the recording exists, for one reason."
  "\`SharedStore\` is injected, never a global."
  "**No fallbacks in tests.**"
  "**No fallbacks in tests.**"
)

if [ "${#SCOPES[@]}" -ne "${#PATTERNS[@]}" ] \
  || [ "${#ADVICE[@]}" -ne "${#PATTERNS[@]}" ] \
  || [ "${#PROBES[@]}" -ne "${#PATTERNS[@]}" ] \
  || [ "${#TABLE_ANCHORS[@]}" -ne "${#PATTERNS[@]}" ] \
  || [ "${#SKILL_ANCHORS[@]}" -ne "${#PATTERNS[@]}" ]; then
  echo "error: the rule arrays are not the same length — a rule is half-added" >&2
  echo "       patterns=${#PATTERNS[@]} scopes=${#SCOPES[@]} advice=${#ADVICE[@]}" >&2
  echo "       probes=${#PROBES[@]} table_anchors=${#TABLE_ANCHORS[@]} skill_anchors=${#SKILL_ANCHORS[@]}" >&2
  exit 1
fi

if [ "${1:-}" = "--self-test" ]; then
  failed=0
  for i in "${!PATTERNS[@]}"; do
    if grep -qE -- "${PATTERNS[$i]}" <<<"${PROBES[$i]}"; then
      echo "  ok   rule $i flags: ${PROBES[$i]}"
    else
      echo "  FAIL rule $i does not match its own probe: ${PROBES[$i]}" >&2
      failed=1
    fi
  done

  # The negatives matter as much: a gate that flags the correct form is a gate
  # people route around. Each of these is a real line from this tree that sits
  # one character away from a rule above — the wire key we *do* send
  # (`stt_prompt`) against the array-of-turns field we no longer do, the test
  # keychain against the production one.
  GOOD=(
    "let prompt: NSDictionary = [\"AXTrustedCheckOptionPrompt\": true]"
    "KeychainStore(service: \"dev.alex.blurt.tests\", account: \"test-\\(UUID().uuidString)\")"
    "case sttPrompt = \"stt_prompt\""
    "private static let transcribePath = \"v1/transcribe/live\""
    "  nonisolated(unsafe) package let defaults: UserDefaults"
  )
  for good in "${GOOD[@]}"; do
    hit=""
    for i in "${!PATTERNS[@]}"; do
      if grep -qE -- "${PATTERNS[$i]}" <<<"$good"; then
        hit="$i"
        break
      fi
    done
    if [ -n "$hit" ]; then
      echo "  FAIL rule $hit flags a correct line: $good" >&2
      failed=1
    else
      echo "  ok   correct form allowed: $good"
    fi
  done

  # Every rule still answers to a documented decision. Scoped to the settled-
  # decisions section rather than the whole guide, so an entry that was deleted can't keep
  # its pin alive by being mentioned in passing somewhere else in AGENTS.md.
  TABLE="$(sed -n '/^## Settled decisions/,/^Release-side invariants/p' "$GUIDE")"
  # The extraction failing would report every rule as unpinned at once, which
  # reads like a catastrophe and is really a renamed heading. Say so instead.
  if [ -z "$TABLE" ]; then
    echo "  FAIL could not find the 'Settled decisions' section in $GUIDE" >&2
    echo "       (the heading or the closing 'Release-side invariants' paragraph moved;" >&2
    echo "       fix the extraction here rather than the anchors below)" >&2
    exit 1
  fi

  # Here-strings, never `printf | grep -q`, throughout this file: grep -q
  # exits at its first match, and a producer still writing gets EPIPE —
  # under pipefail, a false "no match". The table (~30 KB, past a macOS pipe's
  # 16 KB first buffer) did exactly that on CI: rule 3 failing at random.
  for i in "${!PATTERNS[@]}"; do
    if grep -qF -- "${TABLE_ANCHORS[$i]}" <<<"$TABLE"; then
      echo "  ok   rule $i is pinned to its $GUIDE entry"
    else
      echo "  FAIL rule $i has no entry in $GUIDE's settled decisions:" >&2
      echo "       ${TABLE_ANCHORS[$i]}" >&2
      failed=1
    fi
    if grep -qF -- "${SKILL_ANCHORS[$i]}" "$GUARDRAILS"; then
      echo "  ok   rule $i is pinned to $GUARDRAILS"
    else
      echo "  FAIL rule $i has no entry in $GUARDRAILS:" >&2
      echo "       ${SKILL_ANCHORS[$i]}" >&2
      failed=1
    fi
  done

  if [ "$failed" -ne 0 ]; then
    echo "" >&2
    echo "       A rule whose prose is gone is the one failure this gate can't survive:" >&2
    echo "       it would keep firing, keep citing AGENTS.md, and keep sounding right" >&2
    echo "       while enforcing something the project had already reversed. So decide," >&2
    echo "       don't patch: if the entry was only reworded, update the anchor; if the" >&2
    echo "       decision was reversed, delete the rule with it." >&2
    exit 1
  fi
  echo "check-invariants.sh: all ${#PATTERNS[@]} rules live and pinned to their prose"
  exit 0
fi

# git ls-files sees tracked files only, so a brand-new source file is invisible
# here until it is staged — and a scan that skips the file you just wrote reads
# exactly like a scan that approved it. Warn rather than fail, because an
# untracked file is a normal state mid-edit; `git add -N` brings it into scope.
UNTRACKED=$(git ls-files --others --exclude-standard -- Sources Tests App)
if [ -n "$UNTRACKED" ]; then
  echo "note: untracked files are NOT scanned (git add -N to include them):"
  printf '%s\n' "$UNTRACKED" | sed 's/^/  /'
fi

VIOLATION=0
for i in "${!PATTERNS[@]}"; do
  pattern=${PATTERNS[$i]}
  advice=${ADVICE[$i]}
  scope=${SCOPES[$i]}

  # A scope typo kills a rule exactly as quietly as a broken regex does — the
  # file list comes back empty, grep finds nothing, and the rule reports clean
  # forever. The self-test can't see this (it feeds probes on stdin, not files),
  # so the emptiness is checked here, where the real paths are.
  # shellcheck disable=SC2086
  files=$(git ls-files -- $scope)
  if [ -z "$files" ]; then
    echo "error: rule $i has a scope that matches no tracked files: $scope" >&2
    exit 1
  fi

  # grep exits 1 on "no match" (the good case) and 2+ on a bad pattern. Those
  # are distinguished on purpose: `|| true` over both would turn a broken regex
  # into a rule that passes everything.
  # Only the listed files still on disk: one deleted without `git rm` stays in the
  # index, and grep's "No such file" is the same exit 2 as a bad pattern — every
  # mid-refactor `rm` read as "rule 0 is not a valid regex". An array also keeps a
  # path with a space whole, and -H prefixes the path even for a one-file scope,
  # which the comment filter below needs to strip.
  present=()
  while IFS= read -r f; do
    if [ -f "$f" ]; then present+=("$f"); fi
  done <<<"$files"
  [ "${#present[@]}" -gt 0 ] || continue

  status=0
  hits=$(grep -nHE "$pattern" "${present[@]}") || status=$?
  if [ "$status" -gt 1 ]; then
    echo "error: rule $i is not a valid regex (grep exit $status): $pattern" >&2
    exit 1
  fi
  [ -n "$hits" ] || continue

  # Drop whole-line comments and anything marked invariant-ok. Swift `//` and
  # `///`, block-comment continuations, and `#` for the yml/plist scope. The
  # filename:lineno: prefix is stripped for the test, not for the report.
  hits=$(printf '%s\n' "$hits" | awk '
    { body = $0; sub(/^[^:]*:[0-9]+:/, "", body) }
    body ~ /invariant-ok:/ { next }
    body ~ /^[[:space:]]*(#|\/\/|\*|\/\*)/ { next }
    { print }
  ')
  [ -n "$hits" ] || continue

  echo "error: settled decision reintroduced — ${advice}:" >&2
  printf '%s\n' "$hits" | sed 's/^/  /' >&2
  VIOLATION=1
done

[ "$VIOLATION" -eq 0 ] || {
  echo "       Each of these was tried the other way and reverted; see the" >&2
  echo "       'Settled decisions' list in AGENTS.md for what happened. If a task" >&2
  echo "       really needs one, stop and ask — don't route around the gate. Mark a" >&2
  echo "       false positive with a trailing '// invariant-ok: <reason>' comment." >&2
  exit 1
}

echo "${#PATTERNS[@]} settled decisions hold"
