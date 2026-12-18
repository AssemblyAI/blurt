#!/usr/bin/env bash
# Tag + push + publish the notarized DMG produced by release-build.sh.
#
# A published release is never replaced: once it is live, its tag and assets are
# what the README link, the update feed and installed copies point at, and the
# repository's immutable-releases setting locks them (RELEASE.md → Release
# integrity). Pass --republish to finish a publish that failed BEFORE that
# point — a tag or a draft release left behind by a corrupted upload or a failed
# flip. It replaces the draft, and keeps the tag when it already sits on HEAD.
#
# Pass --yes to skip the interactive confirmation. That is how the release
# workflow's publish job runs it: merging the bump PR was the approval.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$REPO_ROOT/App/Blurt"
BUILD_ROOT="$REPO_ROOT/build/release"

REPUBLISH=0
ASSUME_YES=0
for arg in "$@"; do
  case "$arg" in
    --republish) REPUBLISH=1 ;;
    --yes | -y) ASSUME_YES=1 ;;
    *)
      echo "unknown arg: $arg" >&2
      exit 2
      ;;
  esac
done

# shellcheck source=scripts/release-lib.sh
source "$REPO_ROOT/scripts/release-lib.sh"

step "Preflight"
require_tools gh git xcrun awk perl

VERSION="$(require_project_version "$APP_DIR/project.yml")"
DMG="$BUILD_ROOT/Blurt-$VERSION.dmg"
DSYM_ZIP="$BUILD_ROOT/Blurt-$VERSION.app.dSYM.zip"
CHECKSUMS="$BUILD_ROOT/SHA256SUMS"
APPCAST="$BUILD_ROOT/appcast.xml"
[ -f "$DMG" ] || die "DMG not found at $DMG — run scripts/release-build.sh first"
[ -f "$DSYM_ZIP" ] || die "dSYM zip not found at $DSYM_ZIP — run scripts/release-build.sh first"
[ -f "$CHECKSUMS" ] || die "SHA256SUMS not found at $CHECKSUMS — run scripts/release-build.sh first"
[ -f "$APPCAST" ] || die "appcast.xml not found at $APPCAST — run scripts/release-build.sh first"
info "version: $VERSION"
info "dmg:     $DMG"
info "dsym:    $DSYM_ZIP"
info "appcast: $APPCAST"

# The artifacts must have been built from the commit we are about to tag.
# Without this, building at commit A and then pulling any commit that doesn't
# touch CFBundleShortVersionString (a code fix, a doc change) lets this script
# tag commit B and publish A's binary under it — a release whose page and whose
# bits disagree, with every other check still passing. `release.sh` already
# makes exactly this comparison to decide whether a rebuild is needed
# (`dmg_already_built`); the publish step is where it actually protects users.
BUILD_INFO="$BUILD_ROOT/build-info.txt"
[ -f "$BUILD_INFO" ] || die "build provenance not found at $BUILD_INFO — rebuild with scripts/release-build.sh"
BUILT_SHA="$(parse_build_info_git_sha <"$BUILD_INFO")"
[ -n "$BUILT_SHA" ] || die "could not parse the built commit from $BUILD_INFO — rebuild with scripts/release-build.sh"
HEAD_SHA="$(git -C "$REPO_ROOT" rev-parse HEAD)"
[ "$BUILT_SHA" = "$HEAD_SHA" ] \
  || die "DMG was built from $BUILT_SHA but HEAD is $HEAD_SHA — rebuild with scripts/release-build.sh before publishing"
info "built at: $BUILT_SHA (matches HEAD)"
# A staging build polls the staging feed and names a DMG on the staging
# prerelease; shipping it would leave every user updating from a feed nobody
# publishes to.
BUILT_CHANNEL="$(parse_build_info_channel <"$BUILD_INFO")"
[ "$BUILT_CHANNEL" = release ] \
  || die "these artifacts are a '${BUILT_CHANNEL:-no channel}' build, not a release — rebuild without --staging to publish (a staging build goes to scripts/release-stage.sh)"
# The release page leads with the same hand-written notes the update window
# shows. release-build.sh refuses to build a release without them, so at the
# commit it built (checked above) the file is there; this only catches a tree
# that lost it since.
NOTES_FILE="$(release_notes_path "$VERSION")"
[ -f "$NOTES_FILE" ] || die "no release notes at $NOTES_FILE — the build had them; restore the file (RELEASE.md → Release notes)"
info "notes:    $NOTES_FILE"

step "Validate staple"
xcrun stapler validate "$DMG" >/dev/null || die "DMG not stapled — rebuild with release-build.sh"

step "Tag preflight"
TAG="v$VERSION"
RELEASE_STATE="$(release_state "$TAG")"
REMOTE_TAG_COMMIT="$(remote_tag_commit "$TAG")"
# fresh, resume or retag — or a die, for a release that is already live.
PLAN="$(publish_plan "$TAG" "$REPUBLISH" "$RELEASE_STATE" "$REMOTE_TAG_COMMIT" "$HEAD_SHA")"
if [ "$PLAN" = fresh ] && tag_exists_locally "$TAG"; then
  die "tag $TAG exists locally but not on origin — delete it (git tag -d $TAG) and run again"
fi
info "release: $RELEASE_STATE, tag on origin: ${REMOTE_TAG_COMMIT:-none} — plan: $PLAN"

step "Working tree"
require_clean_tree "publishing"

step "Confirm"
SHORT_SHA="$(git -C "$REPO_ROOT" rev-parse --short HEAD)"
SIZE="$(du -h "$DMG" | cut -f1)"
case "$PLAN" in
  resume) ACTION="keep tag $TAG (already at $SHORT_SHA), replace its unpublished draft, and publish a" ;;
  retag) ACTION="MOVE tag $TAG to $SHORT_SHA, replace its unpublished draft, and publish a" ;;
  *) ACTION="tag $TAG at commit $SHORT_SHA, push to origin, and publish a" ;;
esac
cat <<EOF

  About to $ACTION
  GitHub Release.

  DMG: $DMG ($SIZE)

EOF
if [ "$ASSUME_YES" -eq 1 ]; then
  info "--yes given — proceeding without a prompt"
else
  read -r -p "Continue? [y/N]: " ANS
  case "$ANS" in
    y | Y) ;;
    *)
      info "aborted"
      exit 0
      ;;
  esac
fi

if [ "$RELEASE_STATE" = draft ]; then
  step "Delete the unpublished draft"
  # Only ever a draft: publish_plan has already refused a published release.
  gh release delete "$TAG" --yes
fi

if [ "$PLAN" = retag ]; then
  step "Remove the tag from its old commit"
  git -C "$REPO_ROOT" tag -d "$TAG" 2>/dev/null || true
  git -C "$REPO_ROOT" push origin ":refs/tags/$TAG" 2>/dev/null || true
  # Said outright rather than left to the push below to fail on: a tag ruleset
  # that forbids deleting release tags (RELEASE.md → Release integrity) is
  # working as intended here.
  if tag_exists_on_origin "$TAG"; then
    die "could not remove tag $TAG from origin (release tags are protected from deletion) — a version whose tag is on another commit is burned; bump a patch"
  fi
fi

if [ "$PLAN" = resume ]; then
  info "tag $TAG is already on origin at this commit — keeping it"
else
  step "Tag + push"
  git -C "$REPO_ROOT" tag -a "$TAG" -m "$TAG"
  git -C "$REPO_ROOT" push origin "$TAG"
fi

step "GitHub Release"
# Upload under stable, version-less names so
# https://github.com/<owner>/<repo>/releases/latest/download/<name>
# always resolves to the current release (README.md links to that URL).
# gh uses the on-disk basename as the asset's download filename, so we
# hardlink the versioned files to stable names before uploading.
STABLE_DMG="$BUILD_ROOT/Blurt.dmg"
STABLE_DSYM="$BUILD_ROOT/Blurt.app.dSYM.zip"
ln -f "$DMG" "$STABLE_DMG"
ln -f "$DSYM_ZIP" "$STABLE_DSYM"
# appcast.xml is the Sparkle feed. Its name is already stable, and the feed URL
# baked into every installed copy is releases/latest/download/appcast.xml — so
# the feed moves to this release at the same moment /latest does (the draft flip
# below), never before its DMG is verified. Its enclosure names the versioned DMG.
#
# Also upload the versioned DMG ($DMG basename is Blurt-<version>.dmg) — the
# same notarized image under its archival name. SHA256SUMS (generated by
# release-build.sh and folded into the notes below) keys its entry off that
# versioned filename, and it's the name the "Verify published assets" step
# re-downloads, so keep both uploads.
#
# SHA256SUMS itself is NOT attached as an asset: the notarized Developer-ID
# signature is the real integrity/authenticity guarantee (Gatekeeper on first
# open), so the checksums are informational and live in the release notes body.
# Created as a DRAFT on purpose. `--latest` repoints
# releases/latest/download/Blurt.dmg — the URL README.md links — so publishing
# before the assets are verified put a possibly-truncated upload in front of
# users for the length of the verify step. The draft is flipped live at the end,
# after the re-download + sha + staple checks pass. It is also the only order
# that works with immutable releases: every asset has to be attached before the
# flip, because nothing can be added or replaced after it.
#
# --verify-tag: the tag was pushed (or found) above, so gh must use it and never
# create one of its own.
#
# The body is the hand-written notes (comments stripped, as the appcast gets
# them) with GitHub's generated "What's Changed" PR list below: gh prepends
# --notes-file to the --generate-notes output.
release_notes_body <"$NOTES_FILE" | gh release create "$TAG" \
  "$STABLE_DMG" \
  "$DMG" \
  "$STABLE_DSYM" \
  "$APPCAST" \
  --title "$TAG" \
  --notes-file - \
  --generate-notes \
  --verify-tag \
  --draft

# Fold the checksums into the notes (see above for why not as an asset).
RELEASE_BODY="$(gh release view "$TAG" --json body -q .body)"
CHECKSUMS_BODY="$(cat "$CHECKSUMS")"
# shellcheck disable=SC2016  # the single-quoted string is a printf format, not shell expansion
NOTES="$(printf '%s\n\n## Checksums\n\n```\n%s\n```\n' "$RELEASE_BODY" "$CHECKSUMS_BODY")"
gh release edit "$TAG" --notes "$NOTES"

step "Verify published assets"
# Re-download what users will get and confirm it's byte-identical to what we
# built + notarized. Catches a truncated/corrupted upload before you announce.
VERIFY_DIR="$(mktemp -d /tmp/blurt-verify.XXXXXX)"
trap 'rm -rf "$VERIFY_DIR"' EXIT
gh release download "$TAG" --dir "$VERIFY_DIR" \
  --pattern "Blurt-$VERSION.dmg" --pattern "Blurt.dmg" --pattern "appcast.xml"

# A mismatch here means a corrupted upload: re-run with --republish.
verify_against_sums "$CHECKSUMS" "$VERIFY_DIR" "Blurt-$VERSION.dmg" appcast.xml

LOCAL_STABLE_SHA="$(sha256_of_file "$DMG")"
GOT_STABLE_SHA="$(sha256_of_file "$VERIFY_DIR/Blurt.dmg")"
[ "$LOCAL_STABLE_SHA" = "$GOT_STABLE_SHA" ] \
  || die "uploaded Blurt.dmg differs from local build — re-run with --republish"

xcrun stapler validate "$VERIFY_DIR/Blurt-$VERSION.dmg" >/dev/null \
  || die "uploaded Blurt-$VERSION.dmg is not stapled"
xcrun stapler validate "$VERIFY_DIR/Blurt.dmg" >/dev/null \
  || die "uploaded Blurt.dmg is not stapled"

rm -rf "$VERIFY_DIR"
trap - EXIT
info "uploaded assets verified (DMG sha + staple, appcast sha match the local build)"

# Everything checked out — now make it visible and repoint /latest. This is the
# point of no return: with immutable releases on, the tag and these assets are
# locked from here, and --republish refuses a release that got this far.
step "Publish"
gh release edit "$TAG" --draft=false --latest \
  || die "assets verified but flipping the draft live failed — re-run with --republish"

URL="$(gh release view "$TAG" --json url -q .url)"
info "published: $URL"
