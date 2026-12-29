#!/bin/bash
# Which open issues have no PR yet, and which of those are blocked, read through `gh api`.
#
#   scripts/open-issues.sh          open issues no open PR closes, with what each builds on
#   scripts/open-issues.sh --help   this text
#
# An issue counts as taken when an open PR's body closes it (`Fixes #N`,
# `Closes #N`, `Resolves #N`, any case, `owner/repo#N` too) or its timeline holds
# a `connected` link to a PR that no `disconnected` undid. Every other open issue
# is listed (issues only; the issues API returns PRs as well), and under each:
#
#   - a `blocked` label, and a `Blocked on #N` first line of the body;
#   - each open PR, or closed PR that never merged, the body names (`#580`,
#     `owner/repo#580` or a /pull/580 link): an issue filed against an unmerged
#     PR's code can't be picked up without stacking on that PR;
#   - each open PR that mentions it without a closing keyword (the timeline's
#     `cross-referenced` events), qualified as owner/repo#N for other repos.
#
# REST only (`gh api`): some sandboxes refuse GraphQL, which `gh issue` and
# `gh pr` use. One call per listed issue reads its timeline.
set -euo pipefail

REPO="${BLURT_REPO:-AssemblyAI/blurt}"

case "${1:-}" in
  -h | --help)
    awk 'NR == 1 { next } /^#$/ && ++blank == 2 { exit } { sub(/^# ?/, ""); print }' "$0"
    exit 0
    ;;
  "") ;;
  *)
    echo "error: unknown argument '$1' (see --help)" >&2
    exit 2
    ;;
esac

command -v gh >/dev/null 2>&1 || {
  echo "error: gh is not installed" >&2
  exit 1
}

# This repository as an RE2/Oniguruma regex, case-insensitive (GitHub ignores case).
repo_re="(?i:$(printf '%s' "$REPO" | sed 's/[.]/[.]/g'))"

# Open PRs: "<PR>\t<issue it closes>" per closing reference, "<PR>\t" for none.
open_prs="$(gh api --paginate "repos/$REPO/pulls?state=open&per_page=100" --jq "
  .[] | .number as \$pr
  | ([(.body // \"\") | scan(\"(?i)\\\\b(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?)\\\\s*:?\\\\s+(?:$repo_re)?#([0-9]+)\") | .[0]]
     | if length == 0 then [\"\"] else . end)[]
  | \"\(\$pr)\t\(.)\"")"
# Recently closed PRs that never merged.
unmerged="$(gh api "repos/$REPO/pulls?state=closed&per_page=100" \
  --jq '.[] | select(.merged_at == null) | .number')"

is_open_pr() { grep -qx "$1" < <(cut -f1 <<<"$open_prs"); }
is_unmerged_pr() { grep -qx "$1" <<<"$unmerged"; }
closing_pr_of() { awk -F'\t' -v n="$1" '$2 == n { print "#" $1 }' <<<"$open_prs" | paste -sd, - | sed 's/,/, /g'; }

# Open issues: number, title, labels, first body line, then every #N the body
# names (this repo's, not another's), separated by US (\x1f). Not tabs: tab is
# IFS whitespace, so `read` would merge an unlabelled issue's empty field and
# shift the first line and refs one place left.
issues="$(gh api --paginate "repos/$REPO/issues?state=open&per_page=100" --jq "
  .[] | select(.pull_request | not) | .number as \$n
  | (.body // \"\" | gsub(\"\\r\"; \"\")) as \$body
  | [ \$n,
      (.title | gsub(\"\\t\"; \" \")),
      ([.labels[].name] | join(\",\")),
      (\$body | split(\"\\n\")[0] | gsub(\"\\t\"; \" \")),
      ([ (\$body | scan(\"(?:([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+))?#([0-9]+)\")
           | select(.[0] == null or (.[0] | test(\"^$repo_re\$\"))) | .[1]),
         (\$body | scan(\"github[.]com/$repo_re/(?:pull|issues)/([0-9]+)\") | .[0]) ]
       | map(tonumber) | unique | map(select(. != \$n)) | map(tostring) | join(\" \"))
    ] | map(tostring) | join(\"\\u001f\")")"

listed=()
taken=()
total=0
while IFS=$'\x1f' read -r number title labels first refs; do
  [ -n "$number" ] || continue
  total=$((total + 1))
  prs="$(closing_pr_of "$number")"
  if [ -n "$prs" ]; then
    taken+=("#$number (PR $prs)")
    continue
  fi

  # The timeline: links made in the sidebar, and open PRs that mention it.
  timeline="$(gh api --paginate "repos/$REPO/issues/$number/timeline?per_page=100" --jq '
    .[] | if .event == "connected" or .event == "disconnected" then .event
      elif .event == "cross-referenced" and .source.issue.pull_request != null
        and .source.issue.state == "open" then
        .source.issue | ["mention", .number,
          ((.repository_url // "") | split("/") | .[-2:] | join("/"))] | @tsv
      else empty end')"
  links="$(grep -cx connected <<<"$timeline" || true)"
  unlinks="$(grep -cx disconnected <<<"$timeline" || true)"
  if [ "$links" -gt "$unlinks" ]; then
    taken+=("#$number (a linked PR)")
    continue
  fi

  notes=()
  [[ ",$labels," == *",blocked,"* ]] && title="$title  [blocked]"
  shopt -s nocasematch
  [[ "$first" == "blocked on"* ]] && notes+=("$first")
  shopt -u nocasematch
  names=()
  for ref in $refs; do
    if is_open_pr "$ref"; then
      names+=("#$ref (open PR)")
    elif is_unmerged_pr "$ref"; then
      names+=("#$ref (closed, never merged)")
    fi
  done
  if [ "${#names[@]}" -gt 0 ]; then
    notes+=("builds on $(printf '%s, ' "${names[@]}" | sed 's/, $//')")
  fi
  mentions="$(awk -F'\t' -v repo="$REPO" '$1 == "mention" {
    print (tolower($3) == tolower(repo) ? "" : $3) "#" $2
  }' <<<"$timeline" | LC_ALL=C sort -u | paste -sd, - | sed 's/,/, /g')"
  [ -z "$mentions" ] || notes+=("mentioned by open PR $mentions (no closing keyword)")

  listed+=("#$number  $title")
  for note in ${notes[@]+"${notes[@]}"}; do
    listed+=("        $note")
  done
done <<<"$issues"

count="$(printf '%s\n' ${listed[@]+"${listed[@]}"} | grep -c '^#' || true)"
echo "Open issues with no open PR closing them ($count of $total):"
[ "$count" -eq 0 ] || printf '  %s\n' "${listed[@]}"
if [ "${#taken[@]}" -gt 0 ]; then
  echo
  echo "Already taken by an open PR (${#taken[@]}):"
  printf '  %s\n' "${taken[@]}"
fi
echo
echo "An issue that builds on an open PR waits for it rather than stacking on unmerged code;"
echo "label it 'blocked' or start its body 'Blocked on #N' (CLAUDE.md > PR hygiene)."
