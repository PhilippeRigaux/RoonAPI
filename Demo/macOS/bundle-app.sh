#!/bin/bash
set -euo pipefail

app_name="Roon API Explorer"
bundle_id="org.swiftroon.api-explorer"
executable="RoonDemo"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
repository="$(cd "$script_dir/../.." && pwd -P)"
distribution="$repository/dist"
app="$distribution/$app_name.app"
archive="$distribution/RoonAPIExplorer-macOS.zip"

if [[ "${1:-}" == "--help" ]]; then
    printf '%s\n' "Usage: $0" "Build the universal macOS app and ZIP in dist/." \
        'Set ROON_DEMO_ARCHS=arm64 or ROON_DEMO_ARCHS=x86_64 to build one architecture.'
    exit 0
fi
if [[ "$#" != 0 ]]; then
    printf 'Unknown argument: %s\n' "$1" >&2
    exit 1
fi

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

read -r -a architectures <<< "${ROON_DEMO_ARCHS:-arm64 x86_64}"
case "${architectures[*]}" in
    "arm64 x86_64"|"x86_64 arm64"|"arm64"|"x86_64") ;;
    *) fail "Use ROON_DEMO_ARCHS='arm64 x86_64', arm64, or x86_64." ;;
esac
[[ -f "$script_dir/README.md" ]] || fail "Demo/macOS/README.md is required for the bundled help."
[[ -f "$repository/Docs/API.md" ]] || fail "Docs/API.md is required for the bundled API reference."

# Restrict replacement to artifacts previously generated for this app.
if [[ -e "$app" || -L "$app" ]]; then
    [[ -d "$app" && ! -L "$app" ]] || fail "Unexpected item at $app."
    existing_id="$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist")"
    [[ "$existing_id" == "$bundle_id" ]] || fail "The existing app has a different bundle identifier."
fi
if [[ -e "$archive" || -L "$archive" ]]; then
    [[ -f "$archive" && ! -L "$archive" ]] || fail "Unexpected item at $archive."
    archived_id="$(/usr/bin/unzip -p "$archive" "$app_name.app/Contents/Info.plist" | \
        /usr/bin/plutil -extract CFBundleIdentifier raw -o - -)"
    [[ "$archived_id" == "$bundle_id" ]] || fail "The existing ZIP has a different bundle identifier."
fi

mkdir -p "$distribution"
build_dir="$(mktemp -d "${TMPDIR:-/tmp}/roon-api-explorer.XXXXXX")"
stage_dir=""
app_published=0
archive_published=0
finished=0

cleanup() {
    status="$?"
    trap - EXIT
    if [[ -n "$stage_dir" ]]; then
        if [[ "$finished" == 0 ]]; then
            if [[ "$app_published" == 1 ]]; then /bin/rm -rf -- "$app"; fi
            if [[ "$archive_published" == 1 ]]; then /bin/rm -f -- "$archive"; fi
            if [[ -d "$stage_dir/previous.app" ]]; then /bin/mv -- "$stage_dir/previous.app" "$app"; fi
            if [[ -f "$stage_dir/previous.zip" ]]; then /bin/mv -- "$stage_dir/previous.zip" "$archive"; fi
        fi
        /bin/rm -rf -- "$stage_dir"
    fi
    /bin/rm -rf -- "$build_dir"
    exit "$status"
}
trap cleanup EXIT
stage_dir="$(mktemp -d "$distribution/.roon-api-explorer.XXXXXX")"

staged_app="$stage_dir/$app_name.app"
staged_archive="$stage_dir/RoonAPIExplorer-macOS.zip"
resources="$staged_app/Contents/Resources"
binary="$staged_app/Contents/MacOS/$executable"
mkdir -p "$staged_app/Contents/MacOS" "$resources"

inputs=()
for architecture in "${architectures[@]}"; do
    printf '\nBuilding Release for %s\n' "$architecture"
    swift_arguments=(--package-path "$script_dir" --scratch-path "$build_dir/$architecture"
        --manifest-cache none --disable-sandbox --configuration release
        --triple "$architecture-apple-macosx13.0")
    xcrun swift build "${swift_arguments[@]}" --product "$executable"
    products="$(xcrun swift build "${swift_arguments[@]}" --show-bin-path)"
    slice="$products/$executable"
    /usr/bin/lipo "$slice" -verify_arch "$architecture" ||
        fail "The Swift compiler did not produce the $architecture slice."
    inputs+=("$slice")
    if [[ "${#inputs[@]}" == 1 ]]; then
        for resource_bundle in "$products"/*.bundle; do
            if [[ -d "$resource_bundle" ]]; then
                /usr/bin/ditto "$resource_bundle" "$resources/$(basename "$resource_bundle")"
            fi
        done
    fi
done

/usr/bin/lipo -create "${inputs[@]}" -output "$binary"
/bin/chmod 755 "$binary"
for architecture in "${architectures[@]}"; do
    minimum="$(/usr/bin/xcrun vtool -arch "$architecture" -show-build "$binary" |
        /usr/bin/awk '$1 == "minos" {print $2}')"
    [[ "$minimum" == "13.0" ]] || fail "Expected macOS 13.0 for $architecture. Found $minimum."
done

/bin/cp "$script_dir/Packaging/Info.plist" "$staged_app/Contents/Info.plist"
# Keep the two help topics linked after moving them into one resource folder.
/usr/bin/sed 's|](../../Docs/API.md)|](RoonAPI.md)|g' "$script_dir/README.md" > "$resources/DemoGuide.md"
/usr/bin/sed 's|](../Demo/macOS/README.md)|](DemoGuide.md)|g' "$repository/Docs/API.md" > "$resources/RoonAPI.md"
xcrun swift -disable-sandbox -module-cache-path "$build_dir/icon-cache" \
    "$script_dir/Packaging/GenerateIcon.swift" "$resources/AppIcon.icns"
/usr/bin/plutil -lint "$staged_app/Contents/Info.plist"
/usr/bin/sips -g format "$resources/AppIcon.icns"
/usr/bin/codesign --force --sign - --timestamp=none "$staged_app"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$staged_app"

/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$staged_app" "$staged_archive"
/usr/bin/ditto -x -k "$staged_archive" "$stage_dir/extracted"
unpacked="$stage_dir/extracted/$app_name.app"
[[ -x "$unpacked/Contents/MacOS/$executable" ]] || fail "The archived binary is not executable."
for architecture in "${architectures[@]}"; do
    /usr/bin/lipo "$unpacked/Contents/MacOS/$executable" -verify_arch "$architecture"
done
/usr/bin/codesign --verify --deep --strict --verbose=2 "$unpacked"

# Publish the app and matching archive only after both pass verification.
if [[ -d "$app" ]]; then /bin/mv -- "$app" "$stage_dir/previous.app"; fi
if [[ -f "$archive" ]]; then /bin/mv -- "$archive" "$stage_dir/previous.zip"; fi
/bin/mv -- "$staged_app" "$app"
app_published=1
/bin/mv -- "$staged_archive" "$archive"
archive_published=1
finished=1

printf '\nApp: %s\nZIP: %s\n' "$app" "$archive"
