#!/usr/bin/env bash
# Mirror only the exact signed Nutrition artifact. Never build another app or handle a signing key.
set -euo pipefail

readonly UPSTREAM=ivan-s-2001/openmemeband
readonly MIRROR=ivan-s-2001/nutrition-android
readonly PACKAGE=app.falseheat.openmemeband.nutrition
readonly CERT=a4a36cc72c3d10655d03b0b7a44ede4fd685ffaadc505a322a94aababe3b66f4
readonly MAX_APK_BYTES=209715200
readonly MAX_METADATA_BYTES=131072

# Exact version, package, asset URL, certificate and bounded input. Same checker for both feeds.
validate_manifest() {
  local file=$1 repo=$2 tag=$3
  [[ "$repo" == "$UPSTREAM" || "$repo" == "$MIRROR" ]] || return 1
  [[ "$tag" =~ ^v(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})$ ]] || return 1
  [[ "$(stat -c %s "$file")" -le "$MAX_METADATA_BYTES" ]] || return 1
  local version="${tag#v}" expected="https://github.com/$repo/releases/download/$tag/OpenMemeBand-Nutrition-${tag#v}.apk"
  jq -e --arg version "$version" --arg url "$expected" --arg cert "$CERT" \
    --arg package "$PACKAGE" --argjson max "$MAX_APK_BYTES" '
      type == "object" and .channel == "stable" and .packageName == $package and
      .versionName == $version and .url == $url and .certificateSha256 == $cert and
      (.versionCode | type == "number" and . == floor and . > 0 and . < 2100000000) and
      (.size | type == "number" and . == floor and . > 0 and . <= $max) and
      (.sha256 | type == "string" and test("^[0-9a-f]{64}$")) and
      ((.changelog == null) or (.changelog | type == "string" and length <= 131072))
    ' "$file" >/dev/null
}

download_public() {
  local url=$1 file=$2 limit=$3
  curl --fail --silent --show-error --location --retry 2 --max-time 120 \
    --proto '=https' --proto-redir '=https' --max-filesize "$limit" -o "$file" "$url"
  [[ -s "$file" && "$(stat -c %s "$file")" -le "$limit" ]]
}

file_hash() { sha256sum "$1" | cut -d' ' -f1; }

# Compare API asset metadata to the bytes actually downloaded. API digest may be temporarily absent.
verify_asset_metadata() {
  local json=$1 file=$2 name=$3
  local bytes hash digest
  bytes=$(stat -c %s "$file")
  hash=$(file_hash "$file")
  jq -e --arg name "$name" --argjson size "$bytes" \
    '.name == $name and .size == $size and .state == "uploaded"' <<< "$json" >/dev/null || return 1
  digest=$(jq -r '.digest // ""' <<< "$json")
  [[ -z "$digest" || "$digest" == "sha256:$hash" ]]
}

# Verify the stored/uploaded asset, including an actual download fallback if GitHub doesn't return a digest.
verify_mirror_asset() {
  local json=$1 file=$2 name=$3 asset_id digest
  verify_asset_metadata "$json" "$file" "$name" || return 1
  digest=$(jq -r '.digest // ""' <<< "$json")
  if [[ -n "$digest" ]]; then return 0; fi
  asset_id=$(jq -er '.id | select(type == "number" and . == floor and . > 0)' <<< "$json") || return 1
  local attempt tmp="$work/verified-download"
  for attempt in {1..5}; do
    if gh api -H 'Accept: application/octet-stream' "repos/$MIRROR/releases/assets/$asset_id" > "$tmp" &&
      cmp -s "$file" "$tmp"; then
      rm -f "$tmp"
      return 0
    fi
    rm -f "$tmp"
    sleep 3
  done
  return 1
}

# These strict helpers are sourceable for deterministic offline tests.
if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then return 0; fi

[[ "$GITHUB_REPOSITORY" == "$MIRROR" && "$GITHUB_REF" == refs/heads/main ]]
work=$(mktemp -d "${RUNNER_TEMP:-/tmp}/nutrition-mirror.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
umask 077
current=$(gh api "repos/$MIRROR/commits/main" --jq .sha)
if [[ "$current" != "$GITHUB_SHA" ]]; then
  echo "A newer mirror workflow revision exists; waiting for its run."
  exit 0
fi

# A read error must fail visibly; only an actual missing lite artifact is a clean skip.
upstream=$(gh api --paginate --slurp "repos/$UPSTREAM/releases?per_page=100" | jq -c \
  '(add // []) | map(select(.draft == false and .prerelease == false)) | sort_by(.published_at) | last // null')
if [[ "$upstream" == null ]]; then
  echo "No published upstream release yet."
  exit 0
fi
jq -e '.draft == false and .prerelease == false' <<< "$upstream" >/dev/null
manifest_count=$(jq '[.assets[]? | select(.name == "update-nutrition.json")] | length' <<< "$upstream")
if [[ "$manifest_count" == 0 ]]; then
  echo "Upstream nutrition APK has not been published yet."
  exit 0
fi
[[ "$manifest_count" == 1 ]]
tag=$(jq -er '.tag_name' <<< "$upstream")
[[ "$tag" =~ ^v(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})$ ]]
version="${tag#v}"
file="OpenMemeBand-Nutrition-$version.apk"
source_url="https://github.com/$UPSTREAM/releases/download/$tag"
download_public "$source_url/update-nutrition.json" upstream-update.json "$MAX_METADATA_BYTES"
manifest_asset=$(jq -cer '.assets[] | select(.name == "update-nutrition.json")' <<< "$upstream")
verify_asset_metadata "$manifest_asset" upstream-update.json update-nutrition.json
validate_manifest upstream-update.json "$UPSTREAM" "$tag"
code=$(jq -er .versionCode upstream-update.json)
sha=$(jq -er .sha256 upstream-update.json)
size=$(jq -er .size upstream-update.json)
jq -e --arg file "$file" --arg url "$source_url/$file" --argjson size "$size" --arg sha "sha256:$sha" '
  [.assets[]? | select(.name == $file)] as $a |
  ($a | length) == 1 and ($a[0] | .browser_download_url == $url and .size == $size and
    .state == "uploaded" and ((.digest // "") == "" or .digest == $sha))
' <<< "$upstream" >/dev/null
source_sha=$(gh api "repos/$UPSTREAM/commits/$tag" --jq .sha)
[[ "$source_sha" =~ ^[0-9a-f]{40}$ ]]
marker="<!-- nutrition-mirror:$tag:$source_sha:$sha -->"

# A publish already matching this source is a no-op; an older upstream can't downgrade.
releases=$(gh api --paginate --slurp "repos/$MIRROR/releases?per_page=100")
published=$(jq -c '(add // []) | map(select(.draft == false and .prerelease == false)) | sort_by(.published_at) | last // null' <<< "$releases")
if [[ "$published" != null ]]; then
  previous_tag=$(jq -er .tag_name <<< "$published")
  [[ "$previous_tag" =~ ^v(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})$ ]]
  jq -e '[.assets[]? | select(.name == "update.json")] | length == 1' <<< "$published" >/dev/null
  download_public "https://github.com/$MIRROR/releases/download/$previous_tag/update.json" previous.json "$MAX_METADATA_BYTES"
  previous_asset=$(jq -cer '.assets[] | select(.name == "update.json")' <<< "$published")
  verify_asset_metadata "$previous_asset" previous.json update.json
  validate_manifest previous.json "$MIRROR" "$previous_tag"
  previous_code=$(jq -er .versionCode previous.json)
  if (( code < previous_code )); then
    echo "The mirror already has a newer build; refusing a downgrade."
    exit 0
  fi
  if (( code == previous_code )); then
    [[ "$previous_tag" == "$tag" && "$(jq -er .sha256 previous.json)" == "$sha" &&
      "$(jq -er .size previous.json)" == "$size" ]]
    existing=$(jq -cer --arg file "$file" '.assets[] | select(.name == $file and .state == "uploaded")' <<< "$published")
    [[ "$(jq -er .size <<< "$existing")" == "$size" ]]
    digest=$(jq -r '.digest // ""' <<< "$existing")
    if [[ -n "$digest" ]]; then
      [[ "$digest" == "sha256:$sha" ]]
    else
      download_public "https://github.com/$MIRROR/releases/download/$tag/$file" existing.apk "$MAX_APK_BYTES"
      [[ "$(file_hash existing.apk)" == "$sha" && "$(stat -c %s existing.apk)" == "$size" ]]
    fi
    echo "Nutrition $version (versionCode $code) is already mirrored."
    exit 0
  fi
fi
# No published release may be modified even if a manually created tag conflicts.
jq -e --arg tag "$tag" '(add // []) | all(.draft or .tag_name != $tag)' <<< "$releases" >/dev/null

download_public "$source_url/$file" "$file" "$MAX_APK_BYTES"
[[ "$(stat -c %s "$file")" == "$size" && "$(file_hash "$file")" == "$sha" ]]
# GitHub Ubuntu runners have an Android SDK. Install the same build tools as upstream.
if [[ ! -x "$ANDROID_HOME/build-tools/37.0.0/apksigner" ]]; then
  "$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" "build-tools;37.0.0"
fi
tool_dir="$ANDROID_HOME/build-tools/37.0.0"
verified=$("$tool_dir/apksigner" verify --print-certs "$file")
cert=$(sed -nE 's/^.*certificate SHA-256 digest: ([[:xdigit:]]{64})$/\1/p' <<< "$verified" | tr '[:upper:]' '[:lower:]' | sort -u)
[[ "$cert" == "$CERT" ]]
badging=$("$tool_dir/aapt2" dump badging "$file")
grep -F "package: name='$PACKAGE' versionCode='$code' versionName='$version'" <<< "$badging"

# Exact original signed binary; the mirror changes only the manifest's download URL.
jq --arg url "https://github.com/$MIRROR/releases/download/$tag/$file" '.url = $url' upstream-update.json > update.json
validate_manifest update.json "$MIRROR" "$tag"
(sha256sum "$file" update.json upstream-update.json > SHA256SUMS)
{
  printf 'Питание %s — подписанный APK для Android 10+.\n\n' "$version"
  printf 'Это точная копия подписанного APK из [OpenMemeBand %s](https://github.com/%s/releases/tag/%s).\n' "$version" "$UPSTREAM" "$tag"
  printf 'Исходный коммит: https://github.com/%s/commit/%s\n\n' "$UPSTREAM" "$source_sha"
  printf '### Изменения\n'
  jq -r '.changelog // ""' upstream-update.json
  printf '\n%s\n' "$marker"
} > notes.md

# Resume a previous interrupted draft by authoritative numeric ID and own source marker.
# Never delete, overwrite or mutate a published release. A nonmatching draft is an error.
drafts=$(jq -c --arg tag "$tag" --arg marker "$marker" '(add // []) |
  map(select(.draft and (.tag_name == $tag or ((.body // "") | contains($marker)))))' <<< "$releases")
n=$(jq length <<< "$drafts")
[[ "$n" -le 1 ]]
if [[ "$n" == 1 ]]; then
  draft=$(jq -c '.[0]' <<< "$drafts")
  jq -e --arg marker "$marker" '.draft == true and ((.body // "") | contains($marker))' <<< "$draft" >/dev/null
else
  draft=$(gh api -X POST "repos/$MIRROR/releases" -f tag_name="$tag" -f target_commitish="$GITHUB_SHA" \
    -f name="Питание $version" -f body="$(cat notes.md)" -F draft=true -F prerelease=false)
  jq -e --arg marker "$marker" '.draft == true and ((.body // "") | contains($marker))' <<< "$draft" >/dev/null
fi
release_id=$(jq -er '.id | select(type == "number" and . == floor and . > 0)' <<< "$draft")
declare -A verified_ids
for name in "$file" update.json upstream-update.json SHA256SUMS; do
  # The release can still appear temporarily untagged; subsequent reads use ID, not tag.
  latest_draft=$(gh api "repos/$MIRROR/releases/$release_id")
  jq -e --arg marker "$marker" '.draft == true and ((.body // "") | contains($marker))' <<< "$latest_draft" >/dev/null
  matching=$(jq -c --arg name "$name" '[.assets[]? | select(.name == $name)]' <<< "$latest_draft")
  present=$(jq length <<< "$matching")
  [[ "$present" -le 1 ]]
  if [[ "$present" == 1 ]]; then
    asset=$(jq -c '.[0]' <<< "$matching")
    # GitHub can leave an empty 'starter' asset after a failed upload. Recover only the
    # empty placeholder on this exact marker-verified draft, never replace real bytes.
    if jq -e '.state == "starter" and .size == 0' <<< "$asset" >/dev/null; then
      empty_id=$(jq -er '.id | select(type == "number" and . == floor and . > 0)' <<< "$asset")
      gh api -X DELETE "repos/$MIRROR/releases/assets/$empty_id" >/dev/null
      present=0
    fi
  fi
  if [[ "$present" == 0 ]]; then
    upload_url="https://uploads.github.com/repos/$MIRROR/releases/$release_id/assets"
    asset=$(curl --fail-with-body --silent --show-error -X POST \
      -H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github+json" \
      -H "Content-Type: application/octet-stream" --data-binary "@$name" "$upload_url?name=$name")
  fi
  verify_mirror_asset "$asset" "$name" "$name"
  verified_ids[$name]=$(jq -er '.id | select(type == "number" and . == floor and . > 0)' <<< "$asset")
  echo "Verified $name ($(stat -c %s "$name") bytes, $(file_hash "$name"))."
done

# Recheck release history by ID immediately before making the verified draft visible.
current=$(gh api "repos/$MIRROR/commits/main" --jq .sha)
[[ "$current" == "$GITHUB_SHA" ]]
now=$(gh api --paginate --slurp "repos/$MIRROR/releases?per_page=100")
baseline=$(jq -cS '(add // []) | map(select(.draft | not) | {id: .id, tag: .tag_name, assets: [.assets[]? | {id, name, digest}] | sort_by(.id)}) | sort_by(.id)' <<< "$releases")
after=$(jq -cS '(add // []) | map(select(.draft | not) | {id: .id, tag: .tag_name, assets: [.assets[]? | {id, name, digest}] | sort_by(.id)}) | sort_by(.id)' <<< "$now")
[[ "$baseline" == "$after" ]] || { echo "::error::Mirror history changed; rerun before publishing."; exit 1; }
# Final listing prevents any extra or omitted assets from being published on a resumed draft.
final_draft=$(gh api "repos/$MIRROR/releases/$release_id")
jq -e --arg file "$file" --arg marker "$marker" '
  .draft == true and ((.body // "") | contains($marker)) and
  ([.assets[]? | .name] | sort) == ([$file,"update.json","upstream-update.json","SHA256SUMS"] | sort)
' <<< "$final_draft" >/dev/null
for name in "$file" update.json upstream-update.json SHA256SUMS; do
  asset=$(jq -cer --arg name "$name" '.assets[] | select(.name == $name)' <<< "$final_draft")
  [[ "$(jq -er .id <<< "$asset")" == "${verified_ids[$name]}" ]]
  verify_asset_metadata "$asset" "$name" "$name"
done
result=$(gh api -X PATCH "repos/$MIRROR/releases/$release_id" -f tag_name="$tag" -F draft=false -f make_latest=true)
jq -e --arg tag "$tag" '.draft == false and .tag_name == $tag' <<< "$result" >/dev/null
echo "Verified mirror: https://github.com/$MIRROR/releases/tag/$tag"
