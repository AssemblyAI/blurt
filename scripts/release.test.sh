#!/usr/bin/env bash
# Unit tests for the pure helpers in release-lib.sh — the version arithmetic and
# release-target resolution the bump workflow gates on. Plain bash; no
# Mac/network dependencies. Run directly (scripts/release.test.sh) or via
# scripts/check.sh.
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/release-lib.sh
source "$DIR/release-lib.sh"

fails=0

# check <label> <expected> <actual>
check() {
  if [ "$2" = "$3" ]; then
    printf '  ok   %s\n' "$1"
  else
    printf '  FAIL %s — expected [%s], got [%s]\n' "$1" "$2" "$3"
    fails=1
  fi
}

# checkrc <expected-rc> <label> <cmd...>
checkrc() {
  local want="$1" label="$2"
  shift 2
  local got=0
  "$@" || got=$?
  check "$label" "$want" "$got"
}

# checktrue / checkfalse <label> <cmd...>
# For predicates whose contract is truthiness rather than a specific exit code —
# their callers use them in `if` / `&&`. `tag_exists_locally` is the reason these
# exist: it forwards git rev-parse's 128 for an unknown ref, which is false but
# is not 1, so checkrc would pin an exit code nothing depends on.
checktrue() {
  local label="$1"
  shift
  if "$@"; then printf '  ok   %s\n' "$label"; else
    printf '  FAIL %s — expected true, got exit %s\n' "$label" "$?"
    fails=1
  fi
}

checkfalse() {
  local label="$1"
  shift
  if "$@"; then
    printf '  FAIL %s — expected false, got exit 0\n' "$label"
    fails=1
  else printf '  ok   %s\n' "$label"; fi
}

# checkdie <label> <expected-substring> <cmd...>
# For helpers that fail by calling `die` (which exits). The command substitution
# runs them in a subshell, so the exit lands there rather than killing this
# runner. Asserts a nonzero exit AND that the operator-facing message names the
# problem — a guard that fails with an unhelpful message is half-broken.
checkdie() {
  local label="$1" want="$2"
  shift 2
  local out rc=0
  out="$("$@" 2>&1)" || rc=$?
  if [ "$rc" -eq 0 ]; then
    printf '  FAIL %s — expected a nonzero exit, got 0\n' "$label"
    fails=1
  elif [[ "$out" != *"$want"* ]]; then
    printf '  FAIL %s — expected output containing [%s], got [%s]\n' "$label" "$want" "$out"
    fails=1
  else
    printf '  ok   %s\n' "$label"
  fi
}

# Scratch git repo + files for the helpers that read a working tree or a
# project.yml. REPO_ROOT is what release-lib.sh's git helpers operate on; it is
# normally set inside release.sh's main(), which sourcing deliberately skips, so
# pointing it here can't touch the real checkout.
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
# Kept beside the scratch repo rather than inside it: a stray fixture file in the
# working tree is exactly what require_clean_tree is supposed to object to.
FIXTURES="$TMP/fixtures"
SCRATCH_REPO="$TMP/repo"
mkdir -p "$FIXTURES" "$SCRATCH_REPO"
git -C "$SCRATCH_REPO" init --quiet
git -C "$SCRATCH_REPO" config user.email test@example.com
git -C "$SCRATCH_REPO" config user.name "Release Test"
: >"$SCRATCH_REPO/tracked"
git -C "$SCRATCH_REPO" add tracked
git -C "$SCRATCH_REPO" -c commit.gpgsign=false commit --quiet -m "init"
REPO_ROOT="$SCRATCH_REPO"

echo "== is_semver =="
checkrc 0 "0.1.6 is semver" is_semver 0.1.6
checkrc 0 "10.20.30 is semver" is_semver 10.20.30
checkrc 1 "0.1 is not semver" is_semver 0.1
checkrc 1 "v0.1.6 is not semver" is_semver v0.1.6
checkrc 1 "0.1.6-beta is not semver" is_semver 0.1.6-beta

echo "== version_gt =="
checkrc 0 "0.1.6 > 0.1.5" version_gt 0.1.6 0.1.5
checkrc 0 "0.2.0 > 0.1.9" version_gt 0.2.0 0.1.9
checkrc 0 "1.0.0 > 0.9.9" version_gt 1.0.0 0.9.9
checkrc 1 "0.1.5 not > 0.1.5" version_gt 0.1.5 0.1.5
checkrc 1 "0.1.4 not > 0.1.5" version_gt 0.1.4 0.1.5
# The lexical trap: "0.1.10" sorts BEFORE "0.1.9" as a string, so a comparison
# that lost `sort -V` would call the tenth patch older than the ninth — and
# decide_run would refuse the release as "behind main".
checkrc 0 "0.1.10 > 0.1.9 (numeric, not lexical)" version_gt 0.1.10 0.1.9
checkrc 1 "0.1.9 not > 0.1.10" version_gt 0.1.9 0.1.10

echo "== parse_yaml_scalar =="
check "reads an arbitrary key" "Blurt" "$(printf 'name: Blurt\n' | parse_yaml_scalar name)"
check "strips double quotes" "Blurt" "$(printf '        name: "Blurt"\n' | parse_yaml_scalar name)"
check "strips single quotes" "Blurt" "$(printf "        name: 'Blurt'\n" | parse_yaml_scalar name)"
check "absent key -> empty" "" "$(printf 'other: 1\n' | parse_yaml_scalar name)"

echo "== parse_short_version =="
check "parses version" "0.1.5" \
  "$(printf '        CFBundleVersion: "6"\n        CFBundleShortVersionString: "0.1.5"\n' | parse_short_version)"
check "takes first match only" "0.1.5" \
  "$(printf '        CFBundleShortVersionString: "0.1.5"\n        CFBundleShortVersionString: "9.9.9"\n' | parse_short_version)"
check "strips single quotes" "1.2.3" \
  "$(printf "        CFBundleShortVersionString: '1.2.3'\n" | parse_short_version)"

# Pins what the whole-field key match (`$1 == key`) buys over the old unanchored
# substring regex. Note `CFBundleVersionSomethingElse` was NOT a real hazard --
# the old `/CFBundleVersion:/` already required the colon. The two cases that did
# break are a key with a *prefix* and a commented-out key (where the old awk
# printed `$2`, i.e. the literal key name, as the version).
echo "== parse_bundle_version =="
check "parses build number" "6" \
  "$(printf '        CFBundleShortVersionString: "0.1.5"\n        CFBundleVersion: "6"\n' | parse_bundle_version)"
check "ignores a prefixed key" "32" \
  "$(printf '        MyCFBundleVersion: "99"\n        CFBundleVersion: "32"\n' | parse_bundle_version)"
check "ignores a commented-out key" "32" \
  "$(printf '        # CFBundleVersion: "99"\n        CFBundleVersion: "32"\n' | parse_bundle_version)"
check "ignores a longer key sharing the prefix" "32" \
  "$(printf '        CFBundleVersionSomethingElse: "99"\n        CFBundleVersion: "32"\n' | parse_bundle_version)"

echo "== parse_build_info_channel =="
check "reads the channel" "staging" \
  "$(printf 'Blurt 0.1.7\nchannel:      staging\nbuilt: today\n' | parse_build_info_channel)"
# Empty, not a default: publish and stage compare exactly, so a build-info
# missing the line is refused by both rather than shipped as either channel.
check "a build-info without a channel is empty" "" \
  "$(printf 'Blurt 0.1.7\nbuilt: today\n' | parse_build_info_channel)"

echo "== parse_build_info_git_sha =="
check "parses build provenance sha" "0123456789abcdef0123456789abcdef01234567" \
  "$(printf 'Blurt 0.1.7\nbuilt: today\ngit:          0123456789abcdef0123456789abcdef01234567 (0123456)\n' | parse_build_info_git_sha)"
check "missing build provenance sha -> empty" "" \
  "$(printf 'Blurt 0.1.7\nbuilt: today\n' | parse_build_info_git_sha)"

echo "== decide_run =="
check "equal -> publish" "publish" "$(decide_run 0.1.6 0.1.6)"
check "ahead -> bump" "bump" "$(decide_run 0.1.5 0.1.6)"
checkrc 1 "behind -> error" decide_run 0.1.6 0.1.5

echo "== next_patch =="
check "0.1.5 -> 0.1.6" "0.1.6" "$(next_patch 0.1.5)"
check "0.1.9 -> 0.1.10" "0.1.10" "$(next_patch 0.1.9)"
check "1.2.3 -> 1.2.4" "1.2.4" "$(next_patch 1.2.3)"
checkrc 1 "rejects non-semver" next_patch 0.1

echo "== default_target =="
# main ahead of the latest tag -> a merged bump awaits publishing -> target it.
check "main ahead of tag -> that version" "0.1.6" "$(default_target 0.1.6 0.1.5)"
# main == latest tag -> nothing pending -> start the next patch.
check "main == tag -> next patch" "0.1.6" "$(default_target 0.1.5 0.1.5)"
# no tags yet -> start the next patch from main.
check "no tags -> next patch" "0.1.6" "$(default_target 0.1.5 '')"

echo "== identity_listed =="
printf '  1) 602F699488189767137DF15633B967B1371ACD86 "Developer ID Application: Alex Kroman (B2VQF7Q2QY)"\n' \
  | identity_listed 602F699488189767137DF15633B967B1371ACD86
check "present -> rc 0" "0" "$?"
printf '  1) 0000000000000000000000000000000000000000 "Some Other Identity"\n' \
  | identity_listed 602F699488189767137DF15633B967B1371ACD86
check "absent -> rc 1" "1" "$?"

echo "== sha_from_sums =="
check "finds hash by name" "abc123" \
  "$(printf 'abc123  Blurt-0.1.5.dmg\ndef456  Blurt-0.1.5.app.dSYM.zip\n' | sha_from_sums Blurt-0.1.5.dmg)"
check "handles binary-mode star" "abc123" \
  "$(printf 'abc123 *Blurt-0.1.5.dmg\n' | sha_from_sums Blurt-0.1.5.dmg)"
check "missing name -> empty" "" \
  "$(printf 'abc123  Blurt-0.1.5.dmg\n' | sha_from_sums nope.dmg)"
# The shape release-publish.sh actually reads: the one notarized image is listed
# under both its archival and its stable name, and the requested one is not the
# first row. Selecting by position rather than by name would verify the published
# Blurt.dmg against the other entry's digest — a mismatch that reads as "the
# upload is corrupt" on a perfectly good release.
check "selects by name when both published names are listed" "stable" \
  "$(printf 'archival  Blurt-0.1.5.dmg\nstable  Blurt.dmg\n' | sha_from_sums Blurt.dmg)"

echo "== require_tools =="
checkrc 0 "tools on PATH pass" require_tools sh awk
checkdie "a missing tool is named" "missing required tool: blurt-no-such-tool" \
  require_tools blurt-no-such-tool
checkdie "the first missing tool of several is named" "missing required tool: blurt-no-such-tool" \
  require_tools sh blurt-no-such-tool awk
# The --hint arm exists so a tool that isn't preinstalled tells the operator how
# to get it; it must be consumed as an option, not treated as a tool name.
checkdie "--hint text is appended to the failure" "(brew install create-dmg if needed)" \
  require_tools --hint='brew install create-dmg if needed' blurt-no-such-tool
checkrc 0 "--hint alone doesn't become a required tool" \
  require_tools --hint='some hint' sh

echo "== require_project_version =="
printf '        CFBundleVersion: "6"\n        CFBundleShortVersionString: "0.1.5"\n' >"$FIXTURES/project.yml"
check "reads the version out of a project.yml" "0.1.5" "$(require_project_version "$FIXTURES/project.yml")"
printf 'name: Blurt\n' >"$FIXTURES/no-version.yml"
# Every release step gates on this read. An unparseable project.yml must stop the
# run, not yield an empty version that would tag "v" and build the wrong artifact.
checkdie "an unparseable project.yml stops the run" "could not parse CFBundleShortVersionString" \
  require_project_version "$FIXTURES/no-version.yml"
checkdie "a missing project.yml stops the run" "could not parse CFBundleShortVersionString" \
  require_project_version "$FIXTURES/absent.yml"

echo "== require_clean_tree =="
checkrc 0 "a clean tree passes" require_clean_tree "publishing"
printf 'dirty\n' >"$SCRATCH_REPO/tracked"
checkdie "a dirty tree stops the run, naming the action" \
  "commit or stash before publishing" require_clean_tree "publishing"
# An untracked file counts too: release-build.sh's provenance records HEAD, so
# anything uncommitted in the tree would ship unrecorded.
git -C "$SCRATCH_REPO" checkout --quiet -- tracked
printf 'stray\n' >"$SCRATCH_REPO/untracked"
checkdie "an untracked file also stops the run" "working tree dirty" require_clean_tree "building"
rm -f "$SCRATCH_REPO/untracked"
checkrc 0 "the tree is clean again once the stray is gone" require_clean_tree "publishing"

echo "== tag_exists_locally =="
# release-bump.sh refuses to reuse a version whose tag already exists, so a
# false negative here would let a bump PR target an already-released version.
checkfalse "an unknown tag is absent" tag_exists_locally v9.9.9
git -C "$SCRATCH_REPO" tag v9.9.9
checktrue "a created tag is found" tag_exists_locally v9.9.9
git -C "$SCRATCH_REPO" tag -d v9.9.9 >/dev/null

echo "== remote_tag_commit =="
# What decides whether a republish may keep the tag: the COMMIT it names on
# origin. An annotated tag's own object id is a different hash, so comparing
# that to HEAD would move a tag that was already in the right place.
ORIGIN="$TMP/origin.git"
git init --quiet --bare "$ORIGIN"
git -C "$SCRATCH_REPO" remote add origin "$ORIGIN"
SCRATCH_HEAD="$(git -C "$SCRATCH_REPO" rev-parse HEAD)"
check "no such tag on origin -> empty" "" "$(remote_tag_commit v7.0.0)"
git -C "$SCRATCH_REPO" -c tag.gpgsign=false tag -a v7.0.0 -m v7.0.0
git -C "$SCRATCH_REPO" tag v7.0.1
git -C "$ORIGIN" fetch --quiet "$SCRATCH_REPO" 'refs/tags/*:refs/tags/*'
check "an annotated tag is peeled to its commit" "$SCRATCH_HEAD" "$(remote_tag_commit v7.0.0)"
check "a lightweight tag reads as its commit" "$SCRATCH_HEAD" "$(remote_tag_commit v7.0.1)"
# v7.0.1 exists; v7.0 must not match it by prefix.
check "a tag name is matched whole" "" "$(remote_tag_commit v7.0)"
git -C "$SCRATCH_REPO" tag -d v7.0.0 v7.0.1 >/dev/null
git -C "$SCRATCH_REPO" remote remove origin

echo "== release_state =="
# gh is stubbed as a function: GH_REPLY is what it prints, GH_STATUS how it exits.
gh() {
  printf '%s\n' "$GH_REPLY"
  return "$GH_STATUS"
}
GH_REPLY=true GH_STATUS=0
check "isDraft true is a draft" "draft" "$(release_state v1.2.3)"
GH_REPLY=false GH_STATUS=0
check "isDraft false is published" "published" "$(release_state v1.2.3)"
GH_REPLY="release not found" GH_STATUS=1
check "gh's not-found is no release" "none" "$(release_state v1.2.3)"
# An outage read as "no release" would let a publish proceed against one that is
# live, so anything else stops the run.
GH_REPLY="HTTP 502: Bad Gateway" GH_STATUS=1
checkdie "any other gh failure stops the run" "could not look up release v1.2.3" release_state v1.2.3
GH_REPLY="" GH_STATUS=0
checkdie "an answer that is neither true nor false stops the run" "could not read whether" release_state v1.2.3
unset -f gh

echo "== publish_plan =="
# publish_plan <tag> <republish> <release state> <tag commit on origin> <HEAD>
check "nothing exists yet -> tag and create" "fresh" "$(publish_plan v1.2.3 0 none "" aaa)"
checkdie "an existing tag stops a normal publish" "tag v1.2.3 already exists on origin" \
  publish_plan v1.2.3 0 none aaa aaa
checkdie "a leftover draft stops a normal publish" "a draft release for v1.2.3 already exists" \
  publish_plan v1.2.3 0 draft "" aaa
check "republish keeps a tag that is already on HEAD" "resume" "$(publish_plan v1.2.3 1 draft aaa aaa)"
check "republish with the tag pushed but no release yet" "resume" "$(publish_plan v1.2.3 1 none aaa aaa)"
check "republish moves a tag from another commit" "retag" "$(publish_plan v1.2.3 1 draft bbb aaa)"
check "republish with a draft that was never tagged" "retag" "$(publish_plan v1.2.3 1 draft "" aaa)"
checkdie "republish with nothing to redo is refused" "use a normal publish instead" \
  publish_plan v1.2.3 1 none "" aaa
# The rule the whole function exists for: once a release is live, no flag
# replaces it — its tag and assets are what users already have.
checkdie "a published release is never replaced by a republish" "a published release is never replaced" \
  publish_plan v1.2.3 1 published aaa aaa
checkdie "nor by a republish from another commit" "a published release is never replaced" \
  publish_plan v1.2.3 1 published bbb aaa
checkdie "nor by a normal publish" "a published release is never replaced" \
  publish_plan v1.2.3 0 published aaa aaa

echo "== latest_release_tag =="
check "no tags -> empty" "" "$(latest_release_tag)"
git -C "$SCRATCH_REPO" tag v0.1.9
git -C "$SCRATCH_REPO" tag v0.1.10
# Same lexical trap as version_gt, on the other side of the release decision:
# picking "0.1.9" here would make default_target propose a version already
# published.
check "picks the numerically highest, not the lexically last" "0.1.10" "$(latest_release_tag)"
git -C "$SCRATCH_REPO" tag v0.2.0
check "orders across minor versions" "0.2.0" "$(latest_release_tag)"
# Only vX.Y.Z tags are releases. A prerelease or a moving pointer must not be
# read as the latest published version.
git -C "$SCRATCH_REPO" tag v1.0.0-rc1
git -C "$SCRATCH_REPO" tag nightly
git -C "$SCRATCH_REPO" tag v3.0
check "ignores prerelease, non-version, and short tags" "0.2.0" "$(latest_release_tag)"

echo "== previous_release_tag =="
git -C "$SCRATCH_REPO" tag sparkle-staging
check "the release below a new version" "0.2.0" "$(previous_release_tag 0.2.1)"
# A republish rebuilds a version that is already tagged; its changelog must
# still run from the release before it, not be empty.
check "a republished version measures from the one before it" "0.1.10" "$(previous_release_tag 0.2.0)"
check "numerically, not lexically" "0.1.9" "$(previous_release_tag 0.1.10)"
check "nothing below the first release" "" "$(previous_release_tag 0.1.9)"

echo "== scaffold_release_notes =="
SCAFFOLD="$(scaffold_release_notes 0.2.1)"
check "writes the scaffold where the build looks" "$SCRATCH_REPO/release-notes/0.2.1.md" "$SCAFFOLD"
check "measures from the release below" "1" "$(grep -c '^<!-- Commits since v0.2.0 ' "$SCAFFOLD")"
rm -rf "$SCRATCH_REPO/release-notes"
checkdie "no earlier release is refused" "no release tag below 0.1.9" scaffold_release_notes 0.1.9

echo "== Sparkle channels =="
check "the release feed follows /latest" \
  "https://github.com/AssemblyAI/blurt/releases/latest/download/appcast.xml" "$(sparkle_feed_url release)"
check "the staging feed is the staging prerelease" \
  "https://github.com/AssemblyAI/blurt/releases/download/sparkle-staging/appcast.xml" "$(sparkle_feed_url staging)"
check "a release enclosure names its own versioned DMG" \
  "https://github.com/AssemblyAI/blurt/releases/download/v1.2.3/Blurt-1.2.3.dmg" "$(sparkle_enclosure_url release 1.2.3)"
check "a staging enclosure names the staged DMG" \
  "https://github.com/AssemblyAI/blurt/releases/download/sparkle-staging/Blurt-1.2.3.dmg" "$(sparkle_enclosure_url staging 1.2.3)"
check "a release page is its own tag" \
  "https://github.com/AssemblyAI/blurt/releases/tag/v1.2.3" "$(sparkle_release_page_url release 1.2.3)"
check "a staging page is the staging prerelease" \
  "https://github.com/AssemblyAI/blurt/releases/tag/sparkle-staging" "$(sparkle_release_page_url staging 1.2.3)"
checkdie "an unknown channel is refused" "unknown Sparkle channel: beta" sparkle_feed_url beta
checkdie "an unknown channel has no release tag" "unknown Sparkle channel: beta" sparkle_release_tag beta 1.2.3

echo "== verify_against_sums =="
printf 'dmg bytes' >"$FIXTURES/Blurt-1.2.3.dmg"
printf '<rss/>' >"$FIXTURES/appcast.xml"
(cd "$FIXTURES" && shasum -a 256 Blurt-1.2.3.dmg appcast.xml) >"$TMP/SUMS"
checkrc 0 "matching downloads pass" verify_against_sums "$TMP/SUMS" "$FIXTURES" Blurt-1.2.3.dmg appcast.xml
checkdie "a file missing from the sums is refused" "no checksum for other.bin" \
  verify_against_sums "$TMP/SUMS" "$FIXTURES" other.bin
printf 'truncated' >"$FIXTURES/appcast.xml"
checkdie "a changed download is refused" "uploaded appcast.xml differs" \
  verify_against_sums "$TMP/SUMS" "$FIXTURES" Blurt-1.2.3.dmg appcast.xml

echo "== require_sha256 =="
printf 'pinned tool' >"$FIXTURES/tool.zip"
checkrc 0 "a download with the recorded digest passes" \
  require_sha256 "$FIXTURES/tool.zip" "$(sha256_of_file "$FIXTURES/tool.zip")"
checkdie "any other digest is refused" "refusing to use it" \
  require_sha256 "$FIXTURES/tool.zip" 0000000000000000000000000000000000000000000000000000000000000000
# Left on disk, a later step could still run it by path.
checkfalse "and the refused download is removed" test -e "$FIXTURES/tool.zip"

echo "== the signing job =="
# The build job holds the Developer ID key, the notary credential and the
# Sparkle key. Two rules keep other people's code away from them, and both are
# easy to undo by accident, so they are pinned here (RELEASE.md → What runs
# beside the keys).
WORKFLOW="$DIR/../.github/workflows/release.yml"
BUILD_JOB="$(awk '/^  build:$/ {on=1} /^  publish:$/ {on=0} on' "$WORKFLOW" | grep -v '^[[:space:]]*#')"
check "the build job is found in release.yml" "1" "$(printf '%s\n' "$BUILD_JOB" | grep -c 'environment: release-build')"
check "it installs nothing with Homebrew" "0" "$(printf '%s\n' "$BUILD_JOB" | grep -c 'brew ')"
check "it never runs check.sh" "1" "$(printf '%s\n' "$BUILD_JOB" | grep -c 'args=(--skip-checks)')"
# Every secret the workflow hands release-build.sh must be un-exported there, or
# xcodegen, xcodebuild and create-dmg inherit it.
SCRUBBED=" $(sed -n '/^for secret in/,/; do$/p' "$DIR/release-build.sh" | tr -s '\\\n;' ' ') "
# shellcheck disable=SC2016  # ${{ … }} is the workflow's syntax, matched literally
PASSED="$(printf '%s\n' "$BUILD_JOB" | sed -n 's/^[[:space:]]*\(BLURT_[A-Z0-9_]*\): \${{ secrets\..*/\1/p')"
check "the workflow passes secrets to the build" "1" "$([ -n "$PASSED" ] && echo 1)"
for name in $PASSED; do
  check "release-build.sh un-exports $name" "1" "$([[ "$SCRUBBED" == *" $name "* ]] && echo 1)"
done

# The feed every shipped copy polls is written twice — the build-setting default
# in project.yml and the release channel here, which release-build.sh checks the
# built app against. Drift fails every release build, so catch it at test time.
check "project.yml's default feed is the release feed" "$(sparkle_feed_url release)" \
  "$(parse_yaml_scalar BLURT_SPARKLE_FEED_URL <"$DIR/../App/Blurt/project.yml")"

echo "== release_notes_from_subjects =="
NOTES="$(printf '%s\n' \
  'chore: bump to v0.1.57 (#212)' \
  'Add fn as a trigger key (#209)' \
  'Revert "Add "Speak all punctuation" mode (#207)" (#210)' \
  'Add "Speak all punctuation" mode (#207)' \
  'Drop the same-window separator (#206) (#208)' \
  'ci: Bump the github-actions group (#202)' \
  'docs(readme): refresh screenshots' \
  'Merge branch main into feature' \
  'Paste into Electron apps like Codex' | release_notes_from_subjects)"
check "keeps user-facing changes, newest first, without PR numbers" \
  "$(printf '%s\n' '- Add fn as a trigger key' '- Drop the same-window separator' '- Paste into Electron apps like Codex')" \
  "$NOTES"
check "housekeeping only -> empty" "" "$(printf 'chore: bump\nci: pin actions\n' | release_notes_from_subjects)"
check "a revert of something outside the range is dropped on its own" "- Keep this" \
  "$(printf '%s\n' 'Revert "Older change (#1)" (#2)' 'Keep this (#3)' | release_notes_from_subjects)"

echo "== release notes =="
TEMPLATE="$(printf '%s\n' 'Add fn as a trigger key (#209)' 'Odd -- subject' 'Arrow ---> and ---- runs' | release_notes_template 0.1.56)"
check "the scaffold lists the commits as context" "1" "$(printf '%s\n' "$TEMPLATE" | grep -c '^     Add fn as a trigger key (#209)$')"
# "--" can't appear inside an HTML comment; left alone it ends the comment early
# on some renderers and the commit list would ship.
check "the scaffold defuses -- inside the comment" "0" \
  "$(printf '%s\n' "$TEMPLATE" | sed -n '/<!--/,/-->/p' | sed '1d;$d' | grep -c -- '--')"
# The whole point of the scaffold: the bump PR can't pass check until it's written.
checkfalse "the untouched scaffold fails lint" lint_release_notes <<<"$TEMPLATE"
check "the context comment never ships" "- Add fn as a trigger key" \
  "$(printf '%s\n' '<!-- commits:' '     chore: x -->' '' '- Add fn as a trigger key' '' | release_notes_body)"
checktrue "good notes pass" lint_release_notes <<<"$(printf '%s\n' \
  '<!-- context -->' \
  '- Add fn as a trigger key' \
  '- Paste now works in Codex and other Electron apps on macOS' \
  '- Fix a stray space before dictated text in Google Docs')"
checkfalse "no bullets fails" lint_release_notes <<<'<!-- only a comment -->'
# Each rule gets its own offender, so a rule that silently stops matching fails
# here rather than letting that kind of copy through.
lint_rule() { # <label> <expected message substring> <notes line>
  local out
  out="$(lint_release_notes <<<"$3")"
  check "$1" "1" "$(printf '%s\n' "$out" | grep -c -F -- "$2")"
}
lint_rule "a leftover TODO" "still has the TODO" 'TODO: write the release notes'
lint_rule "a heading or prose line" "must be a '- ' bullet" '## New in this version'
lint_rule "an over-long bullet" "characters (max 100)" "- Add $(printf 'x%.0s' {1..100})"
lint_rule "a lowercase start" "capitalized verb" '- added fn as a trigger key'
lint_rule "a \"we\" bullet" "not what \"we\" did" '- We added fn as a trigger key'
lint_rule "a banned phrase" 'filler phrase "seamless"' '- Add seamless pasting'
lint_rule "banned phrases ignore case" 'filler phrase "under the hood"' '- Improve things Under The Hood'
lint_rule "a PR number" "PR/issue number" '- Add fn as a trigger key (#209)'
lint_rule "a commit prefix" "commit-style prefix" '- Fix: paste in Codex'
# shellcheck disable=SC2016  # literal backticks are the offender under test
lint_rule "code formatting" "code formatting" '- Fix `paste` in Codex'
lint_rule "a filename" "filename" '- Fix a crash in KeyInjector.swift'
lint_rule "a snake_case identifier" "snake_case" '- Fix the word_boost setting'
lint_rule "a camelCase identifier" "camelCase" '- Fix a crash in pasteText'
lint_rule "an emoji" "emoji" '- Add fn as a trigger key 🎉'
lint_rule "more than six bullets" "7 bullets (max 6)" "$(printf -- '- Add thing %s\n' 1 2 3 4 5 6 7)"
# Notes are committed in the bump PR, so their directory must not be ignored —
# they once lived under docs/, which .gitignore keeps local-only, and neither
# the bump nor the notes commit could add them.
checkfalse "release notes are not gitignored" \
  git -C "$DIR/.." check-ignore -q "$(REPO_ROOT="$DIR/.." release_notes_path 9.9.9)"
# The setting's real name has to be sayable; a banned "enhanced" once blocked it.
checktrue "Blurt's own feature names pass" lint_release_notes <<<'- Fix styles not applying when Enhanced transcripts is on'
# Reported line numbers must point at the file, not at the comment-stripped text
# — the bump scaffold opens with a long comment.
check "line numbers count the comment's lines" "line 5: still has the TODO — write the notes" \
  "$(printf '%s\n' '<!-- one' 'two' 'three -->' '' 'TODO: write' | lint_release_notes)"
checktrue "proper nouns aren't identifiers" lint_release_notes <<<'- Support macOS 15 and paste into YouTube and ChatGPT'

echo "== Sparkle helpers =="
check "reads the public key setting" "abc123+/=" \
  "$(printf '    SPARKLE_PUBLIC_ED_KEY: "abc123+/="\n' | parse_sparkle_public_key)"
# The placeholder project.yml ships with must never reach a release: an app
# built with it rejects every update signature for good.
checkfalse "the placeholder key is not a key" sparkle_key_is_set REPLACE_WITH_SPARKLE_PUBLIC_ED_KEY
checkfalse "an empty key is not a key" sparkle_key_is_set ""
checktrue "a real key is a key" sparkle_key_is_set "pfIShU4dEXqPd5ObYNfDBiQWcXozk7estwzTnF9BamQ="
SIGN_OUT='sparkle:edSignature="c2lnbmF0dXJl+/=" length="12345"'
check "parses the signature" "c2lnbmF0dXJl+/=" "$(printf '%s\n' "$SIGN_OUT" | parse_sign_update_attr sparkle:edSignature)"
check "parses the length" "12345" "$(printf '%s\n' "$SIGN_OUT" | parse_sign_update_attr length)"
check "a missing attribute is empty" "" "$(printf 'garbage\n' | parse_sign_update_attr length)"
APPCAST="$(render_appcast 1.2.3 45 https://example.invalid/Blurt-1.2.3.dmg c2ln 99 https://example.invalid/notes "Mon, 01 Jan 2026 00:00:00 +0000")"
# Sparkle compares the build number, so it is the field that must be the
# CFBundleVersion — a short version there would never read as newer.
check "the appcast carries the build number as sparkle:version" "1" \
  "$(printf '%s\n' "$APPCAST" | grep -c '<sparkle:version>45</sparkle:version>')"
check "the enclosure carries the signature and length" "1" \
  "$(printf '%s\n' "$APPCAST" | grep -c 'url="https://example.invalid/Blurt-1.2.3.dmg" type="application/octet-stream" sparkle:edSignature="c2ln" length="99"')"
check "no changelog -> no description" "0" "$(printf '%s\n' "$APPCAST" | grep -c '<description')"
APPCAST="$(render_appcast 1.2.3 45 https://example.invalid/Blurt-1.2.3.dmg c2ln 99 https://example.invalid/notes \
  "Mon, 01 Jan 2026 00:00:00 +0000" "$(printf '%s\n' '- Faster paste' '- Handles a ]]> in a subject')")"
check "the changelog is a Markdown description" "1" \
  "$(printf '%s\n' "$APPCAST" | grep -c '<description sparkle:format="markdown"><!\[CDATA\[- Faster paste')"
if command -v xmllint >/dev/null; then
  # A "]]>" in a subject would end the CDATA early and break the whole feed.
  checkrc 0 "a changelog containing ]]> stays well-formed XML" xmllint --noout - <<<"$APPCAST"
  check "and reads back verbatim" "- Handles a ]]> in a subject" \
    "$(xmllint --xpath 'string(//item/description)' - <<<"$APPCAST" | grep -F ']]>')"
fi

echo "== signed appcast =="
# The shape sign_update leaves: the feed, then a comment carrying the signature
# and the byte count it covers.
SIGNED_PART="$(printf '%s\n' "$APPCAST")"
SIGNED_FEED="$FIXTURES/signed-appcast.xml"
printf '%s\n<!-- sparkle-signatures:\nedSignature: c2lnbmVk+/=\nlength: %s\n-->\n' \
  "$SIGNED_PART" "$(printf '%s\n' "$SIGNED_PART" | wc -c | tr -d ' ')" >"$SIGNED_FEED"
check "reads the feed's signature" "c2lnbmVk+/=" "$(appcast_signature_field edSignature <"$SIGNED_FEED")"
check "an unsigned feed has no signature" "" "$(printf '%s\n' "$APPCAST" | appcast_signature_field edSignature)"
checkrc 0 "splits a signed feed at its signature block" signed_appcast_content "$SIGNED_FEED" "$FIXTURES/content.xml"
# Byte for byte: this is what the signature is verified over.
check "the signed content is the feed as rendered" "$(printf '%s\n' "$SIGNED_PART" | shasum -a 256)" \
  "$(shasum -a 256 <"$FIXTURES/content.xml")"
checkrc 1 "an unsigned feed has no signed content" signed_appcast_content <(printf '%s\n' "$APPCAST") "$FIXTURES/content.xml"
# Bytes slipped in between the signed feed and its block: Sparkle would split the
# file at the block, so trusting the stated length here would check other bytes.
sed 's/^<!-- sparkle-signatures:$/<!-- slipped in -->\n&/' "$SIGNED_FEED" >"$FIXTURES/padded-appcast.xml"
checkrc 1 "a block that isn't where its length says is refused" \
  signed_appcast_content "$FIXTURES/padded-appcast.xml" "$FIXTURES/content.xml"
if command -v xmllint >/dev/null; then
  checkrc 0 "a signed feed is still well-formed XML" xmllint --noout "$SIGNED_FEED"
fi
# The app must require the signed feed, and Sparkle refuses to start an updater
# that does without SUVerifyUpdateBeforeExtraction — release-build.sh reads both
# out of the built app, which is too late to find out a PR dropped one.
for key in SURequireSignedFeed SUVerifyUpdateBeforeExtraction; do
  check "project.yml sets $key" "true" "$(parse_yaml_scalar "$key" <"$DIR/../App/Blurt/project.yml")"
done

if [ "$fails" -eq 0 ]; then
  echo "release-lib.sh: all tests passed"
else
  echo "release-lib.sh: TESTS FAILED"
fi
exit "$fails"
