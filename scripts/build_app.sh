#!/usr/bin/env bash
set -euo pipefail

usage() {
    printf 'Usage: %s\nBuild a local GeminiAutoApprove.app under .build.\n' "${0##*/}"
}

case "${1-}" in
    -h|--help) usage; exit 0 ;;
    "") ;;
    *) usage >&2; exit 2 ;;
esac

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$project_root"

product=GeminiAutoApprover
output="$project_root/.build/GeminiAutoApprove.app"
swift build --configuration release --product "$product" >&2
bin_dir="$(swift build --configuration release --show-bin-path)"

staging="$(mktemp -d "$project_root/.build/.app-build.XXXXXX")"
trap 'rm -rf -- "$staging"' EXIT
bundle="$staging/GeminiAutoApprove.app"
previous="$staging/previous.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
install -m 755 "$bin_dir/$product" "$bundle/Contents/MacOS/$product"
cp "Sources/$product/Info.plist" "$bundle/Contents/Info.plist"
install -m 644 Assets/AppIcon.icns "$bundle/Contents/Resources/AppIcon.icns"
/usr/bin/codesign --force --sign - "$bundle" >&2
/usr/bin/codesign --verify --strict "$bundle"

if [[ -e "$output" || -L "$output" ]]; then
    mv -- "$output" "$previous"
fi
if ! mv -- "$bundle" "$output"; then
    if [[ -e "$previous" || -L "$previous" ]]; then
        if ! mv -- "$previous" "$output"; then
            trap - EXIT
            printf 'Previous app retained at %s\n' "$previous" >&2
        fi
    fi
    exit 1
fi
printf '%s\n' "$output"
