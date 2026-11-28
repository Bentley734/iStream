#!/bin/bash
set -euo pipefail
project="$(cd "$(dirname "$0")" && pwd)"
platform="${1:-all}"
case "$platform" in all|macOS|iOS|tvOS) ;; *) echo "Usage: $0 [all|macOS|iOS|tvOS]" >&2; exit 2 ;; esac
if [[ "$platform" == macOS ]]; then bash "$project/fetch-video-dependencies.sh" mac
else bash "$project/fetch-video-dependencies.sh" apple; fi
if [[ "${ISTREAM_SKIP_GENERATE:-0}" != 1 ]]; then
    xcodegen generate --spec "$project/project.yml"
fi
mkdir -p "$project/dist"
version="$(sed -n 's/^  MARKETING_VERSION: //p' "$project/project.yml")"
for target in macOS iOS tvOS; do
    if [[ "$platform" != all && "$platform" != "$target" ]]; then continue; fi
    case "$target" in
        macOS) sdk=macosx; destination='generic/platform=macOS'; products=Release ;;
        iOS) sdk=iphoneos; destination='generic/platform=iOS'; products=Release-iphoneos ;;
        tvOS) sdk=appletvos; destination='generic/platform=tvOS'; products=Release-appletvos ;;
    esac
    xcodebuild -project "$project/iStream.xcodeproj" -scheme "iStream-$target" \
        -configuration Release -sdk "$sdk" -destination "$destination" \
        -derivedDataPath "$project/build/$target" CODE_SIGNING_ALLOWED=NO build
    app="$project/build/$target/Build/Products/$products/iStream.app"
    if [[ "$target" == macOS ]]; then
        icon="$(plutil -extract CFBundleIconFile raw "$app/Contents/Info.plist")"
        if [[ ! -s "$app/Contents/Resources/${icon%.icns}.icns" ]]; then
            echo "Missing macOS app icon: $icon" >&2
            exit 1
        fi
        codesign --force --deep --sign - "$app"
        codesign --verify --deep --strict "$app"
        ditto "$app" "$project/dist/iStream.app"
        ditto -c -k --sequesterRsrc --keepParent "$app" "$project/dist/iStream-macOS-v${version}.zip"
    else
        stage="$(mktemp -d)"
        mkdir -p "$stage/Payload"
        ditto "$app" "$stage/Payload/iStream.app"
        ditto -c -k "$stage" "$project/dist/iStream-$target-v${version}-unsigned.ipa"
        rm -rf "$stage"
    fi
done
