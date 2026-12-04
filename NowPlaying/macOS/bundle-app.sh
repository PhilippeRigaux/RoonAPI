#!/bin/bash
set -euo pipefail

app_name="Roon Now Playing"
bundle_id="org.swiftroon.now-playing"
executable="RoonNowPlaying"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
repository="$(cd "$script_dir/../.." && pwd -P)"
distribution="$repository/dist"
app="$distribution/$app_name.app"
archive="$distribution/RoonNowPlaying-macOS-arm64.zip"

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

if [[ "${1:-}" == "--help" && "$#" == 1 ]]; then
    printf '%s\n' "Usage: $0" "Build the arm64 macOS app and ZIP in dist/."
    exit 0
fi
[[ "$#" == 0 ]] || fail "Pass --help for usage."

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
build_dir="$(mktemp -d "${TMPDIR:-/tmp}/roon-now-playing.XXXXXX")"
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
stage_dir="$(mktemp -d "$distribution/.roon-now-playing.XXXXXX")"

staged_app="$stage_dir/$app_name.app"
staged_archive="$stage_dir/RoonNowPlaying-macOS-arm64.zip"
resources="$staged_app/Contents/Resources"
binary="$staged_app/Contents/MacOS/$executable"
mkdir -p "$staged_app/Contents/MacOS" "$resources"

swift_arguments=(--package-path "$script_dir" --scratch-path "$build_dir" --manifest-cache none \
    --disable-sandbox --configuration release --triple arm64-apple-macosx13.0)
xcrun swift build "${swift_arguments[@]}" --product "$executable"
products="$(xcrun swift build "${swift_arguments[@]}" --show-bin-path)"
/bin/cp "$products/$executable" "$binary"
[[ "$(/usr/bin/lipo -archs "$binary")" == arm64 ]] || fail "The binary must be arm64."
minimum="$(/usr/bin/xcrun vtool -show-build "$binary" | /usr/bin/awk '$1 == "minos" {print $2}')"
[[ "$minimum" == "13.0" ]] || fail "Expected macOS 13.0. Found $minimum."

/bin/cp "$script_dir/Packaging/Info.plist" "$staged_app/Contents/Info.plist"
/bin/cp "$script_dir/README.md" "$resources/Help.md"
xcrun swift -disable-sandbox -module-cache-path "$build_dir/icon-cache" \
    "$repository/Demo/macOS/Packaging/GenerateIcon.swift" "$resources/AppIcon.icns"
/usr/bin/plutil -lint "$staged_app/Contents/Info.plist"
/usr/bin/sips -g format "$resources/AppIcon.icns"
/usr/bin/codesign --force --sign - --timestamp=none "$staged_app"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$staged_app"

/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$staged_app" "$staged_archive"
/usr/bin/ditto -x -k "$staged_archive" "$stage_dir/extracted"
unpacked="$stage_dir/extracted/$app_name.app"
[[ -x "$unpacked/Contents/MacOS/$executable" ]] || fail "The archived binary is not executable."
[[ "$(/usr/bin/lipo -archs "$unpacked/Contents/MacOS/$executable")" == arm64 ]] ||
    fail "The archived binary must be arm64."
/usr/bin/codesign --verify --deep --strict --verbose=2 "$unpacked"

if [[ -d "$app" ]]; then /bin/mv -- "$app" "$stage_dir/previous.app"; fi
if [[ -f "$archive" ]]; then /bin/mv -- "$archive" "$stage_dir/previous.zip"; fi
/bin/mv -- "$staged_app" "$app"
app_published=1
/bin/mv -- "$staged_archive" "$archive"
archive_published=1
finished=1

printf '\nApp: %s\nZIP: %s\n' "$app" "$archive"
