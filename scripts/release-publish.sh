#!/usr/bin/env bash
# Tag + push + publish the notarized DMG produced by release-build.sh.
# Creation only. Preserve every existing tag, draft and published release.
#
# Pass --yes to skip the interactive confirmation. That is how the release
# workflow's publish job runs it: the human gate has already happened there, as
# the required approval on the `release-publish` environment.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$REPO_ROOT/App/Blurt"
BUILD_ROOT="$REPO_ROOT/build/release"

ASSUME_YES=0
for arg in "$@"; do
  case "$arg" in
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
require_tools gh git xcrun awk perl jq shasum

VERSION="$(require_project_version "$APP_DIR/project.yml")"
is_semver "$VERSION" || die "invalid release version: $VERSION"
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
# bits disagree, with every other check still passing.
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

verify_against_sums "$CHECKSUMS" "$BUILD_ROOT" "Blurt-$VERSION.dmg" "Blurt-$VERSION.app.dSYM.zip" appcast.xml
# Bind both download names to the checksums checked above. A file changed
# during confirmation or upload must never become the new reference value.
DMG_SUM="$(sha_from_sums "Blurt-$VERSION.dmg" <"$CHECKSUMS")"
SYMBOLS_SUM="$(sha_from_sums "Blurt-$VERSION.app.dSYM.zip" <"$CHECKSUMS")"
FEED_SUM="$(sha_from_sums appcast.xml <"$CHECKSUMS")"
PUBLIC_SUMS="$DMG_SUM  Blurt-$VERSION.dmg
$DMG_SUM  Blurt.dmg
$SYMBOLS_SUM  Blurt.app.dSYM.zip
$FEED_SUM  appcast.xml"
step "Validate staple"
xcrun stapler validate "$DMG" >/dev/null || die "DMG not stapled — rebuild with release-build.sh"

# Inventory includes unpublished drafts, which a lookup by tag can miss.
# A failed or malformed page must never look like an unused version.
release_inventory() {
  gh api 'repos/{owner}/{repo}/releases?per_page=100' --paginate --slurp \
    | jq -ec --arg tag "$TAG" '
        select(type == "array" and length > 0 and all(.[]; type == "array"))
        | add
        | select(all(.[]; (.tag_name | type == "string") and (.draft | type == "boolean")
            and (.prerelease | type == "boolean")))
        | map(if .tag_name == $tag then {id, tag_name, draft, prerelease, assets}
              else {tag_name, draft, prerelease} end)
      ' || die "could not verify the release list — check GitHub before retrying"
}

# Compare both version numbers against the highest published Mac version.
# An abandoned tag or an iOS prerelease is not the previous Mac build.
require_new_version() {
  local releases="$1" previous prior_spec prior_build build
  previous="$(jq -er '
    [.[] | select(.draft == false and .prerelease == false)
      | .tag_name | select(test("^v[0-9]+\\.[0-9]+\\.[0-9]+$"))]
    | max_by(.[1:] | split(".") | map(tonumber))
  ' <<<"$releases")" || die "could not establish a previous Mac release"
  version_gt "$VERSION" "${previous#v}" || die "$TAG must be newer than $previous"
  prior_spec="$(gh api -H 'Accept: application/vnd.github.raw+json' \
    "repos/{owner}/{repo}/contents/App/Blurt/project.yml?ref=$previous")" \
    || die "could not read the project at $previous"
  [ "v$(parse_short_version <<<"$prior_spec")" = "$previous" ] || die "$previous version mismatch"
  prior_build="$(parse_bundle_version <<<"$prior_spec")"
  build="$(parse_bundle_version <"$APP_DIR/project.yml")"
  [[ "$prior_build" =~ ^[0-9]+$ && "$build" =~ ^[0-9]+$ ]] && [ "$build" -gt "$prior_build" ] \
    || die "build $build must be higher than $previous's build $prior_build"
}

TAG="v$VERSION"

step "Working tree"
require_clean_tree "publishing"

step "Confirm"
SHORT_SHA="$(git -C "$REPO_ROOT" rev-parse --short HEAD)"
SIZE="$(du -h "$DMG" | cut -f1)"
cat <<EOF

  About to tag $TAG at commit $SHORT_SHA, push to origin and publish a GitHub Release.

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

step "Check for existing tags and releases"
if tag_exists_locally "$TAG" || tag_exists_on_origin "$TAG"; then
  die "tag $TAG already exists — preserve it and inspect the original run"
fi
RELEASES="$(release_inventory)"
jq -e --arg tag "$TAG" 'all(.[]; .tag_name != $tag)' <<<"$RELEASES" >/dev/null \
  || die "a release or draft for $TAG already exists — inspect it before proceeding"
require_new_version "$RELEASES"

step "Tag + push"
git -C "$REPO_ROOT" tag -a "$TAG" -m "$TAG" "$HEAD_SHA"
git -C "$REPO_ROOT" push origin "refs/tags/$TAG"

# Compare the remote annotated tag object with the one just created locally.
# Comparing target_commitish alone would miss a tag moved after creation.
check_tag() {
  local want remote
  want="$(git -C "$REPO_ROOT" rev-parse "refs/tags/$TAG")"
  remote="$(git -C "$REPO_ROOT" ls-remote --refs --tags origin "refs/tags/$TAG")"
  [ "$remote" = "$want"$'\t'"refs/tags/$TAG" ] || die "remote tag $TAG changed — stop and investigate"
}
check_tag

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
# Include the checksums in the draft creation to avoid a separate notes edit.
{
  release_notes_body <"$NOTES_FILE"
  # shellcheck disable=SC2016  # Markdown code fence
  printf '\n## Checksums\n\n```\n%s\n```\n' "$PUBLIC_SUMS"
} | gh release create "$TAG" "$DMG" "$STABLE_DMG" "$STABLE_DSYM" "$APPCAST" \
  --title "$TAG" --notes-file - --generate-notes --draft --verify-tag --target "$HEAD_SHA"

# Only publish a single draft with precisely the four files we uploaded.
# Pin its ID and compare GitHub's asset digests again after the re-download.
draft_id() {
  local inventory="$1"
  jq -er --arg tag "$TAG" --arg sums "$PUBLIC_SUMS" '
    [.[] | select(.tag_name == $tag)]
    | select(length == 1) | .[0]
    | select(.draft and .prerelease == false and (.id | type == "number"))
    | select(all(.assets[]; .state == "uploaded" and (.digest | startswith("sha256:"))))
    | select(([.assets[] | (.digest | ltrimstr("sha256:")) + "  " + .name] | sort)
        == ($sums | split("\n") | sort))
    | .id
  ' <<<"$inventory" || die "unexpected draft or assets for $TAG — stop and inspect GitHub"
}
RELEASES="$(release_inventory)"
DRAFT_ID="$(draft_id "$RELEASES")"
info "created draft $DRAFT_ID for $TAG at $HEAD_SHA"

step "Verify draft assets"
VERIFY_DIR="$(mktemp -d /tmp/blurt-verify.XXXXXX)"
trap 'rm -rf "$VERIFY_DIR"' EXIT
gh release download "$TAG" --dir "$VERIFY_DIR" \
  --pattern "Blurt-$VERSION.dmg" --pattern Blurt.dmg --pattern Blurt.app.dSYM.zip --pattern appcast.xml
(cd "$VERIFY_DIR" && shasum -a 256 -c - <<<"$PUBLIC_SUMS") \
  || die "download differs from the build — preserve the draft for investigation"
for image in "Blurt-$VERSION.dmg" Blurt.dmg; do
  xcrun stapler validate "$VERIFY_DIR/$image" >/dev/null || die "$image is not stapled"
done

step "Publish"
RELEASES="$(release_inventory)"
[ "$(draft_id "$RELEASES")" = "$DRAFT_ID" ] || die "draft changed during verification"
require_new_version "$RELEASES"
check_tag
gh api --method PATCH "repos/{owner}/{repo}/releases/$DRAFT_ID" -F draft=false -f make_latest=true \
  --jq .html_url || die "publication status unknown — inspect $TAG on GitHub before taking any action"
