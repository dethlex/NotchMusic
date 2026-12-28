#!/bin/bash
# Cuts a GitHub release from main: tests, an ad-hoc signed universal build, a zip, a tag and release notes.
#
#   scripts/release.sh              next minor version after the latest v* tag
#   scripts/release.sh 2.0          an explicit version
#   scripts/release.sh --dry-run    everything except publishing; also runs off main and with local changes
#   scripts/release.sh --skip-tests

set -euo pipefail

cd "$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"

version=""
dry_run=false
skip_tests=false
for arg in "$@"; do
    case "$arg" in
        --dry-run) dry_run=true ;;
        --skip-tests) skip_tests=true ;;
        -h|--help) sed -n '2,7p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        -*) echo "error: unknown option $arg" >&2; exit 2 ;;
        *) version="$arg" ;;
    esac
done

step() { printf '\n==> %s\n' "$*"; }
die() { echo "error: $*" >&2; exit 1; }
# A release must come from a clean, pushed main; a dry run only reports what would have stopped it.
require() { if $dry_run; then echo "warning: $*" >&2; else die "$*"; fi; }

for tool in xcodebuild gh codesign lipo ditto shasum; do
    command -v "$tool" >/dev/null || die "$tool is not installed"
done

step "Checking the repository"
git fetch --quiet --tags origin
[ "$(git rev-parse --abbrev-ref HEAD)" = main ] || require "not on main"
[ -z "$(git status --porcelain)" ] || require "the working tree has uncommitted changes"
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || require "HEAD differs from origin/main"

last_tag="$(git tag --list 'v*' --sort=-v:refname | head -1)"
released="$(git tag --points-at HEAD --list 'v*' | head -1)"
[ -z "$released" ] || require "this commit is already released as $released"

if [ -z "$version" ]; then
    if [ -n "$last_tag" ]; then
        IFS=. read -r major minor _ <<< "${last_tag#v}"
        version="$major.$((minor + 1))"
    else
        version="1.0"
    fi
fi
[[ "$version" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || die "'$version' is not a version like 1.2 or 1.2.3"
tag="v$version"
[ -z "$(git tag --list "$tag")" ] || die "tag $tag already exists"
build_number="$(git rev-list --count HEAD)"
echo "Version $version (build $build_number), previous release: ${last_tag:-none}"

mkdir -p build/logs
project=(-project NotchMusic.xcodeproj -scheme NotchMusic)

if $skip_tests; then
    step "Skipping tests"
else
    step "Running tests"
    log=build/logs/release-tests.log
    if ! xcodebuild test "${project[@]}" -destination 'platform=macOS' -derivedDataPath build/DerivedData > "$log" 2>&1; then
        grep -E "error:|Executed [0-9]+ tests" "$log" | tail -20 >&2
        die "tests failed, see $log"
    fi
    grep -E "Executed [0-9]+ tests" "$log" | tail -1
fi

step "Building"
log=build/logs/release-build.log
# Ad-hoc signing keeps the developer's certificate, and the Apple ID in its name, out of the download;
# DEPLOYMENT_POSTPROCESSING strips the debug symbols, which carry absolute paths of the build machine.
if ! xcodebuild build "${project[@]}" -configuration Release -destination 'generic/platform=macOS' \
    -derivedDataPath build/ReleaseData \
    CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO DEPLOYMENT_POSTPROCESSING=YES \
    MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build_number" > "$log" 2>&1; then
    grep -E "error:" "$log" | tail -20 >&2
    die "the build failed, see $log"
fi
app=build/ReleaseData/Build/Products/Release/NotchMusic.app
binary="$app/Contents/MacOS/NotchMusic"

step "Checking the build"
codesign --verify --deep --strict "$app"
signature="$(codesign -dvv "$app" 2>&1)"
[[ "$signature" == *Signature=adhoc* ]] || die "the build is not ad-hoc signed"
archs="$(lipo -archs "$binary")"
[[ "$archs" == *arm64* && "$archs" == *x86_64* ]] || die "the build is not universal: $archs"
built_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
[ "$built_version" = "$version" ] || die "the build reports version $built_version"
for leak in "/Users/" "$HOME" "$(id -un)" "notchmusic.debug"; do
    if LC_ALL=C grep -rqaF -e "$leak" "$app"; then
        die "the build contains '$leak'"
    fi
done
echo "Ad-hoc signed, $archs, no local paths or debug hooks"

step "Packaging"
zip_name="NotchMusic-$version.zip"
rm -rf build/release
mkdir -p build/release
ditto "$app" build/release/NotchMusic.app
(cd build/release && ditto -c -k --sequesterRsrc --keepParent NotchMusic.app "$zip_name")
zip="build/release/$zip_name"
sha="$(shasum -a 256 "$zip" | cut -d' ' -f1)"
echo "$zip, $(stat -f %z "$zip") bytes, SHA-256 $sha"

notes=build/release/notes.md
{
    gh api -X POST 'repos/{owner}/{repo}/releases/generate-notes' \
        -f tag_name="$tag" -f target_commitish="$(git rev-parse HEAD)" \
        ${last_tag:+-f previous_tag_name="$last_tag"} --jq .body
    cat <<EOF

## Installation

1. Download \`$zip_name\`, unzip it and move \`NotchMusic.app\` to Applications.
2. The app is not notarized, so macOS refuses to open it the first time. Allow it in System Settings → Privacy & Security, or remove the quarantine flag in Terminal: \`xattr -dr com.apple.quarantine /Applications/NotchMusic.app\`
3. Allow NotchMusic to control Music when macOS asks. The build is ad-hoc signed, so macOS asks again after every update.

Requires macOS 14 or later and a MacBook with a notch. The build is universal: Apple silicon and Intel.

SHA-256 of the archive: \`$sha\`
EOF
} > "$notes"

if $dry_run; then
    step "Dry run: nothing published. Release notes would be:"
    cat "$notes"
    exit 0
fi

step "Publishing $tag"
gh release create "$tag" "$zip" --target "$(git rev-parse HEAD)" --title "NotchMusic $version" --notes-file "$notes"

step "Checking the published archive"
download="$(mktemp -d)"
trap 'rm -rf "$download"' EXIT
gh release download "$tag" --pattern "$zip_name" --dir "$download"
[ "$(shasum -a 256 "$download/$zip_name" | cut -d' ' -f1)" = "$sha" ] || die "the published archive differs from the local one"
git fetch --quiet --tags origin
echo "Released $tag: $(gh release view "$tag" --json url --jq .url)"
