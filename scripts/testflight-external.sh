#!/usr/bin/env bash
# Sourced by testflight.sh. Apple credentials stay on the protected runner.
asc() {
  local response method="$1" path="$2"
  shift 2
  if [ "$#" = 1 ]; then set -- --data "$1"; fi
  # Pass the authorization header through stdin, never a process argument.
  if ! response="$(curl -q --silent --show-error --fail-with-body --globoff --max-time 45 \
    --header @- --header 'Content-Type: application/json' --request "$method" \
    "$@" "https://api.appstoreconnect.apple.com/v1/$path" \
    <<<"Authorization: Bearer $jwt")"; then
    jq -r '.errors[] | "\(.code): \(.detail)"' <<<"$response" >&2 || true
    die "App Store Connect failed on $method ${path%%\?*}"
  fi
  if [ "$method" = GET ]; then printf '%s\n' "$response"; fi
}

one_id() {
  jq -er --arg resource "$1" '
    if (.data | length) == 1 then .data[0].id
    else error("Expected one matching " + $resource) end'
}

what_to_test() {
  local id="$1" body="$2" current localization
  current="$(asc GET "betaBuildLocalizations?filter[build]=$id&filter[locale]=en-US")"
  if jq -e '.data == []' <<<"$current" >/dev/null; then
    asc POST betaBuildLocalizations "$(jq -n --arg id "$id" --arg text "$body" '
      {data:{type:"betaBuildLocalizations",attributes:{locale:"en-US",whatsNew:$text},
        relationships:{build:{data:{type:"builds",id:$id}}}}}')"
  else
    localization="$(one_id 'en-US localization' <<<"$current")"
    if [ "$(jq -r '.data[0].attributes.whatsNew' <<<"$current")" != "$body" ]; then
      asc PATCH "betaBuildLocalizations/$localization" "$(jq -n --arg id "$localization" --arg text "$body" '
        {data:{type:"betaBuildLocalizations",id:$id,attributes:{whatsNew:$text}}}')"
    fi
  fi
}

distribute_external() {
  local key_file="$1" bundle_id="$2" marketing="$3" number="$4" link="$5" notes_file="$6"
  local jwt app group id detail state members
  # altool writes the token and diagnostics to stderr on some Xcode versions.
  jwt="$(xcrun altool --generate-jwt --api-key "$ASC_KEY_ID" --api-issuer "$ASC_ISSUER_ID" \
    --p8-file-path "$key_file" 2>&1 | grep -E '^eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$')" \
    || die "could not generate App Store Connect token"
  if [ "${GITHUB_ACTIONS:-}" = true ]; then printf '::add-mask::%s\n' "$jwt"; fi
  app="$(asc GET "apps?filter[bundleId]=$bundle_id" | one_id 'Blurt app')"
  group="$(asc GET "betaGroups?filter[app]=$app&filter[isInternalGroup]=false&filter[publicLinkEnabled]=true&limit=200" \
    | jq --arg link "$link" '.data |= map(select(.attributes.publicLink == $link and
      .attributes.isInternalGroup == false and .attributes.publicLinkEnabled == true))' \
    | one_id 'enabled external group for the Blurt invite')"
  id="$(asc GET "builds?filter[app]=$app&filter[version]=$number&filter[preReleaseVersion.version]=$marketing&filter[preReleaseVersion.platform]=IOS&filter[processingState]=VALID&filter[expired]=false&filter[buildAudienceType]=APP_STORE_ELIGIBLE" \
    | one_id 'processed iOS build eligible for external testing')"

  detail="$(asc GET "builds/$id/buildBetaDetail")"
  state="$(jq -er '.data.attributes.externalBuildState' <<<"$detail")"
  case "$state" in
    READY_FOR_BETA_SUBMISSION | WAITING_FOR_BETA_REVIEW | IN_BETA_REVIEW | BETA_APPROVED | READY_FOR_BETA_TESTING | IN_BETA_TESTING) ;;
    *) die "check TestFlight $marketing ($number) in App Store Connect before retrying: $state" ;;
  esac

  # Both IDs already belong to this app. App Store Connect accepts one
  # relationship filter, so check membership by build before making any writes.
  members="$(asc GET "betaGroups?filter[builds]=$id&filter[id]=$group")"
  what_to_test "$id" "$(release_notes_body <"$notes_file")"
  if ! jq -e '.data.attributes.autoNotifyEnabled == true' <<<"$detail" >/dev/null; then
    local detail_id
    detail_id="$(jq -er '.data.id' <<<"$detail")"
    asc PATCH "buildBetaDetails/$detail_id" "$(jq -n --arg id "$detail_id" '
      {data:{type:"buildBetaDetails",id:$id,attributes:{autoNotifyEnabled:true}}}')"
  fi
  if ! jq -e --arg group "$group" 'any(.data[]; .id == $group)' <<<"$members" >/dev/null; then
    asc POST "builds/$id/relationships/betaGroups" "$(jq -n --arg id "$group" '
      {data:[{type:"betaGroups",id:$id}]}')"
  fi

  # Adding a group can advance the state. Don't submit or notify twice on retry.
  state="$(asc GET "builds/$id/buildBetaDetail" | jq -er '.data.attributes.externalBuildState')"
  case "$state" in
    READY_FOR_BETA_SUBMISSION)
      asc POST betaAppReviewSubmissions "$(jq -n --arg id "$id" '
        {data:{type:"betaAppReviewSubmissions",relationships:{build:{data:{type:"builds",id:$id}}}}}')"
      state="Submitted for TestFlight review"
      ;;
    READY_FOR_BETA_TESTING)
      asc POST buildBetaNotifications "$(jq -n --arg id "$id" '
        {data:{type:"buildBetaNotifications",relationships:{build:{data:{type:"builds",id:$id}}}}}')"
      state="Started testing"
      ;;
    WAITING_FOR_BETA_REVIEW | IN_BETA_REVIEW | BETA_APPROVED | IN_BETA_TESTING) ;;
    *) die "unexpected external TestFlight state: $state" ;;
  esac
  echo "External TestFlight $marketing ($number) — $state. [Join the beta]($link)" | tee -a "$GITHUB_STEP_SUMMARY"
}
