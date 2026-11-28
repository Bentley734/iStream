#!/bin/bash
set -euo pipefail
project="$(cd "$(dirname "$0")" && pwd)"
bash "$project/fetch-video-dependencies.sh" mobile
xcodegen generate --spec "$project/project.yml"
version="$(sed -n 's/^  MARKETING_VERSION: //p' "$project/project.yml")"
output="$project/dist/iStream-iOS-Legacy-v${version}-unsigned.ipa"
build="$project/build/legacy"
# Keep availability checks enabled while allowing the local sideloading build to target iOS 14.
xcodebuild -project "$project/iStream.xcodeproj" -scheme iStream-iOS-Legacy     -configuration Release -sdk iphoneos -destination 'generic/platform=iOS'     -derivedDataPath "$build" CODE_SIGNING_ALLOWED=NO __DIAGNOSE_INVALID_DEPLOYMENT_TARGET_AS_ERROR=NO build
app="$build/Build/Products/Release-iphoneos/iStream Legacy.app"
min_os="$(plutil -extract MinimumOSVersion raw "$app/Info.plist")"
if [[ "$min_os" != "14.0" ]]; then
    printf 'Expected iOS 14.0 deployment target, found %s\n' "$min_os" >&2
    exit 1
fi
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/Payload" "$project/dist"
ditto "$app" "$stage/Payload/iStream Legacy.app"
ditto -c -k "$stage" "$output"
printf '%s\n' "$output"
