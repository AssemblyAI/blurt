#!/usr/bin/env bash
# Exercise the publisher against local Git repositories and a fake GitHub.
# No Apple identity, network, live release, or user's Git configuration.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GH_TOKEN GITHUB_TOKEN
export GIT_ALLOW_PROTOCOL=file GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export PATH="$tmp/bin:$PATH"
mkdir "$tmp/bin"
cat >"$tmp/bin/xcrun" <<'SH'
#!/bin/sh
[ "$1 $2" = "stapler validate" ]
SH
cat >"$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
case "$*" in
  "api repos/{owner}/{repo}/releases?per_page=100 --paginate --slurp")
    [ "$CASE" != unavailable ] || exit 1
    if [ "$CASE" = malformed ]; then echo '[null]'; exit 0; fi
    if [ "$CASE" = changed_local ]; then echo changed >build/release/appcast.xml; fi
    jq -cs . "$STATE"/page*
    ;;
  "api -H Accept: application/vnd.github.raw+json repos/{owner}/{repo}/contents/App/Blurt/project.yml?ref=v1.0.10")
    echo 'CFBundleShortVersionString: "1.0.10"'
    if [ "$CASE" = stale ]; then echo 'CFBundleVersion: "13"'; else echo 'CFBundleVersion: "12"'; fi
    ;;
  "release create v1.0.11 "*)
    echo draft >>"$STATE/writes"
    [[ " $* " == *" --draft --verify-tag --target $(git rev-parse HEAD) "* ]]
    cat >"$STATE/notes"
    cd build/release
    shasum -a 256 Blurt.dmg Blurt-1.0.11.dmg Blurt.app.dSYM.zip appcast.xml \
      | jq -Rn '[{tag_name:"v1.0.11",id:42,draft:true,prerelease:false,
          assets:[inputs | split("  ") | {name:.[1],state:"uploaded",digest:("sha256:" + .[0])}]}]' \
        >"$STATE/page3"
    ;;
  "api repos/{owner}/{repo}/releases/tags/sparkle-staging")
    [ "$CASE" != stage_missing ] || exit 1
    jq -n --arg mode "$CASE" --arg writes "$(cat "$STATE/writes")" '
      {tag_name:"sparkle-staging",immutable:($mode == "stage_immutable"),draft:false,
        prerelease:($mode != "stage_live"),
        id:(if $mode == "stage_swapped" and $writes != "" then 43 else 42 end)}'
    ;;
  "release upload sparkle-staging "*)
    [ "$5" = --clobber ]
    basename "$4" >>"$STATE/writes"
    ;;
  "release download v1.0.11 --dir "* | "release download sparkle-staging --dir "*)
    dest="$5"
    shift 5
    while [ "$#" -gt 0 ]; do
      [ "$1" = --pattern ]
      cp "build/release/$2" "$dest/"
      shift 2
    done
    case "$CASE" in
      corrupt) echo tampered >>"$dest/Blurt.app.dSYM.zip" ;;
      moved) git --git-dir="$STATE/remote" update-ref refs/tags/v1.0.11 "$(git rev-parse HEAD)" ;;
      swapped | extra | flipped)
        case "$CASE" in
          swapped) filter='.[0].id = 43' ;;
          extra) filter='.[0].assets += [.[0].assets[0]]' ;;
          flipped) filter='.[0].draft = false' ;;
        esac
        jq "$filter" "$STATE/page3" >"$STATE/new"
        mv "$STATE/new" "$STATE/page3"
        ;;
    esac
    ;;
  "api --method PATCH repos/{owner}/{repo}/releases/42 -F draft=false -f make_latest=true --jq .html_url")
    echo publish >>"$STATE/writes"
    [ "$CASE" != lost_response ] || exit 1
    ;;
  *) echo "unexpected gh call: $*" >>"$STATE/writes"; exit 1 ;;
esac
SH
chmod +x "$tmp/bin/"*

exercise() (
  export CASE="$1" STATE="$tmp/$1"
  local want="$2" message="$3" rc=0 before
  mkdir -p "$STATE/repo/App/Blurt" "$STATE/repo/scripts" "$STATE/repo/release-notes"
  cd "$STATE/repo"
  git init -q
  git config user.name Publisher
  git config user.email test@example.invalid
  git init --bare -q "$STATE/remote"
  git remote add origin "$STATE/remote"
  cp "$root"/scripts/release-{lib,publish,stage}.sh scripts/
  echo 'build/' >.gitignore
  printf 'CFBundleVersion: "13"\nCFBundleShortVersionString: "1.0.11"\n' >App/Blurt/project.yml
  echo '- Improve dictation' >release-notes/1.0.11.md
  git add .
  git commit -qm candidate
  mkdir -p build/release
  (
    cd build/release
    printf 'git: %s\nchannel: release\n' "$(git rev-parse HEAD)" >build-info.txt
    for file in Blurt-1.0.11.dmg Blurt-1.0.11.app.dSYM.zip appcast.xml; do echo "$file" >"$file"; done
    shasum -a 256 Blurt-* appcast.xml >SHA256SUMS
  )
  : >"$STATE/writes"
  echo '[{"tag_name":"v1.0.9","draft":false,"prerelease":false},{"tag_name":"ios-v9.0.0","draft":false,"prerelease":true}]' >"$STATE/page1"
  echo '[{"tag_name":"v1.0.10","draft":false,"prerelease":false}]' >"$STATE/page2"
  set --
  case "$CASE" in
    old_option) set -- --republish ;;
    local_tag) git tag v1.0.11 ;;
    remote_tag) git push -q origin HEAD:refs/tags/v1.0.11 ;;
    no_origin) git remote remove origin ;;
    live | draft)
      echo "[{\"tag_name\":\"v1.0.11\",\"draft\":$([ "$CASE" = draft ] && echo true || echo false),\"prerelease\":false}]" >"$STATE/page3"
      ;;
    newer) echo '[{"tag_name":"v2.0.0","draft":false,"prerelease":false}]' >"$STATE/page3" ;;
    tampered) echo bad >build/release/appcast.xml ;;
  esac
  before="$(git --git-dir="$STATE/remote" show-ref --tags || true)"
  if [[ "$CASE" == stage_* ]]; then
    printf 'git: %s\nchannel: staging\n' "$(git rev-parse HEAD)" >build/release/build-info.txt
    if [ "$CASE" = stage_tampered ]; then echo bad >>build/release/appcast.xml; fi
    if [ "$CASE" = stage_wrong_commit ]; then echo 'channel: staging' >build/release/build-info.txt; fi
    bash scripts/release-stage.sh >"$STATE/log" 2>&1 || rc=$?
  else
    bash scripts/release-publish.sh --yes "$@" >"$STATE/log" 2>&1 || rc=$?
  fi
  if [ "$CASE" = stage_success ]; then
    [ "$rc" -eq 0 ] || {
      cat "$STATE/log"; exit 1
    }
  elif [ "$CASE" = success ]; then
    [ "$rc" -eq 0 ] || {
      cat "$STATE/log"; exit 1
    }
    grep -q '  Blurt.app.dSYM.zip$' "$STATE/notes"
  elif [ "$rc" -eq 0 ] || ! grep -Fq -- "$message" "$STATE/log"; then
    cat "$STATE/log"
    echo "expected failure: $CASE ($message)" >&2
    exit 1
  fi
  if [ "$CASE" = lost_response ]; then
    # A retry from a clean checkout sees only the remote tag. It must leave
    # both the release and the latest pointer untouched.
    git tag -d v1.0.11 >/dev/null
    if bash scripts/release-publish.sh --yes >"$STATE/retry" 2>&1; then exit 1; fi
    grep -q "already exists" "$STATE/retry"
  fi
  if [ -z "$want" ] || [[ "$CASE" == stage_* ]]; then
    [ "$(git --git-dir="$STATE/remote" show-ref --tags || true)" = "$before" ]
  else
    [ "$(git --git-dir="$STATE/remote" rev-parse 'v1.0.11^{}')" = "$(git rev-parse HEAD)" ]
  fi
  [ "$(cat "$STATE/writes")" = "$want" ] || {
    cat "$STATE/writes"; exit 1
  }
  echo "  ok   $CASE"
)

exercise old_option "" "unknown arg"
exercise local_tag "" "already exists"
exercise remote_tag "" "already exists"
exercise no_origin "" "could not check tag"
exercise unavailable "" "could not verify the release list"
exercise malformed "" "could not verify the release list"
exercise live "" "release or draft"
exercise draft "" "release or draft"
exercise newer "" "must be newer"
exercise stale "" "must be higher"
exercise tampered "" "differs"
exercise corrupt draft "download differs"
exercise swapped draft "draft changed"
exercise extra draft "unexpected draft"
exercise flipped draft "unexpected draft"
exercise changed_local draft "unexpected draft"
exercise moved draft "remote tag"
exercise lost_response $'draft\npublish' "publication status unknown"
exercise success $'draft\npublish' ""
exercise stage_missing "" "expected an existing mutable"
exercise stage_live "" "expected an existing mutable"
exercise stage_immutable "" "expected an existing mutable"
exercise stage_tampered "" "differs"
exercise stage_wrong_commit "" "another commit"
exercise stage_swapped "Blurt-1.0.11.dmg" "changed before feed upload"
exercise stage_success $'Blurt-1.0.11.dmg\nappcast.xml' ""
