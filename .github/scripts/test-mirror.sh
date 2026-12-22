#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/mirror.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
tag=v0.1.0
url="https://github.com/$UPSTREAM/releases/download/$tag/OpenMemeBand-Nutrition-0.1.0.apk"
sha=$(printf "%064d" 1)
jq -n --arg url "$url" --arg cert "$CERT" --arg package "$PACKAGE" --arg sha "$sha" '{
  versionName:"0.1.0",versionCode:200,packageName:$package,url:$url,sha256:$sha,size:12345,
  certificateSha256:$cert,channel:"stable",changelog:"Test"
}' > "$tmp/good.json"
validate_manifest "$tmp/good.json" "$UPSTREAM" "$tag"
for mutation in '.packageName = "app.falseheat.openmemeband"' '.versionCode = 0' '.versionCode = 1.5' '.versionCode = "200"' '.versionCode = 2100000000' '.size = 1.5' '.size = 209715201' '.url += "?x=1"' '.url |= sub("OpenMemeBand-Nutrition"; "OpenMemeBand")' '.url |= sub("github.com"; "evil.test")' '.certificateSha256 = "wrong"' '.sha256 = "bad"' '.channel = "nightly"' '.versionName = "0.1.1"' ; do
  jq "$mutation" "$tmp/good.json" > "$tmp/bad.json"
  if validate_manifest "$tmp/bad.json" "$UPSTREAM" "$tag"; then
    echo "Incorrectly accepted: $mutation" >&2
    exit 1
  fi
done
jq --arg url "https://github.com/$MIRROR/releases/download/$tag/OpenMemeBand-Nutrition-0.1.0.apk" '.url = $url' "$tmp/good.json" > "$tmp/mirror.json"
validate_manifest "$tmp/mirror.json" "$MIRROR" "$tag"
if validate_manifest "$tmp/mirror.json" "$UPSTREAM" "$tag"; then exit 1; fi
if validate_manifest "$tmp/good.json" "$MIRROR" "$tag"; then exit 1; fi
# Verify digest, exact bytes and failed API metadata.
printf 'apk fixture' > "$tmp/asset"
hash=$(file_hash "$tmp/asset")
bytes=$(stat -c %s "$tmp/asset")
asset=$(jq -n --arg digest "sha256:$hash" --argjson size "$bytes" '{name:"apk",state:"uploaded",size:$size,digest:$digest}')
verify_asset_metadata "$asset" "$tmp/asset" apk
if verify_asset_metadata "$(jq '.digest = "bad"' <<< "$asset")" "$tmp/asset" apk; then exit 1; fi
if verify_asset_metadata "$(jq '.size += 1' <<< "$asset")" "$tmp/asset" apk; then exit 1; fi
if verify_asset_metadata "$(jq '.state = "starter"' <<< "$asset")" "$tmp/asset" apk; then exit 1; fi
echo "Mirror metadata, edition, signer fingerprint and asset byte checks passed."
