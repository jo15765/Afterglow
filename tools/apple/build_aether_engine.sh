#!/usr/bin/env bash
# Builds the AetherEngine player for one Apple platform (third_party/vesper_aether).
#
#   tools/apple/build_aether_engine.sh <ios|tvos> <output dir>
#
# Writes <output dir>/VesperAetherEngine.xcframework (AetherEngine + the
# app's bridge, one dynamic framework, with AetherEngine's resource bundle
# inside it) and one xcframework per dynamic framework AetherEngine brings
# (FFmpeg as AetherLib*). Device slice only: the simulator builds don't
# embed the engine and play with mpv.
#
# macOS + Xcode only (the iOS / tvOS GitHub workflows). AetherEngine 7.x is
# built with Xcode 27 upstream (Xcode 26.3 checked best effort): an
# installed Xcode 27 is used for this build when the runner has one
# (DEVELOPER_DIR), the app itself keeps the default Xcode.
set -euo pipefail

platform="${1:?ios or tvos}"
out="${2:?output dir}"
here="$(cd "$(dirname "$0")/../.." && pwd)"
package="$here/third_party/vesper_aether/engine"

case "$platform" in
  ios) destination='generic/platform=iOS'; sdk=iphoneos ;;
  tvos) destination='generic/platform=tvOS'; sdk=appletvos ;;
  *) echo "platform: ios or tvos" >&2; exit 2 ;;
esac

xcode27="$(ls -d /Applications/Xcode_27*.app /Applications/Xcode-27*.app 2>/dev/null | sort -V | tail -1 || true)"
if [ -n "$xcode27" ]; then
  export DEVELOPER_DIR="$xcode27/Contents/Developer"
fi
echo "Xcode for the engine: $(xcodebuild -version | tr '\n' ' ')"

work="$(mktemp -d)"
derived="$work/derived"
mkdir -p "$out"

(
  cd "$package"
  # Fetch the engine first: Xcode 26 needs a fix in its sources
  # (tools/apple/aether_xcode26_fixes.py), then build without updating them.
  xcodebuild -resolvePackageDependencies \
    -scheme VesperAetherEngine \
    -derivedDataPath "$derived" \
    -skipPackagePluginValidation \
    -skipMacroValidation
  python3 "$here/tools/apple/aether_xcode26_fixes.py" "$derived/SourcePackages/checkouts/AetherEngine"
  xcodebuild build \
    -scheme VesperAetherEngine \
    -destination "$destination" \
    -configuration Release \
    -derivedDataPath "$derived" \
    -skipPackageUpdates \
    -skipPackagePluginValidation \
    -skipMacroValidation \
    SKIP_INSTALL=NO \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    ONLY_ACTIVE_ARCH=NO \
    DEBUG_INFORMATION_FORMAT=dwarf \
    'LD_RUNPATH_SEARCH_PATHS=$(inherited) @executable_path/Frameworks @loader_path/Frameworks @loader_path/..'
)

products="$derived/Build/Products/Release-$sdk"
engine="$(find "$products" -maxdepth 3 -type d -name 'VesperAetherEngine.framework' | head -1)"
if [ -z "$engine" ]; then
  echo "::error::VesperAetherEngine.framework not built" >&2
  find "$products" -maxdepth 3 | head -60 >&2
  exit 1
fi
echo "engine: ${engine#"$products"/}"

# SwiftPM resource bundles (AetherEngine's silent-atmos.mp4 + privacy
# manifest): inside the engine framework, where AetherEngine's Bundle.module
# looks (the bundle of the code calling it).
find "$products" -maxdepth 2 -type d -name '*.bundle' | while read -r bundle; do
  echo "resources: $(basename "$bundle")"
  rm -rf "$engine/$(basename "$bundle")"
  cp -R "$bundle" "$engine/"
done

# The licenses that must travel with the binary (AetherEngine's
# docs/licensing.md): LibTrueHD (TrueHDObjectAudio trait) = its LICENSE
# (MIT + Apache-2.0 parts) and NOTICE; AetherEngine's and libdovi's too.
mkdir -p "$engine/Licenses"
for pkg in AetherEngine LibTrueHD LibDovi; do
  dir="$derived/SourcePackages/checkouts/$pkg"
  [ -d "$dir" ] || continue
  for f in "$dir"/LICENSE* "$dir"/NOTICE* "$dir"/COPYING*; do
    [ -f "$f" ] || continue
    cp "$f" "$engine/Licenses/$pkg-$(basename "$f")"
    echo "license: $pkg-$(basename "$f")"
  done
done

wrap() {
  local framework="$1" name
  name="$(basename "$framework" .framework)"
  rm -rf "$out/$name.xcframework"
  xcodebuild -create-xcframework -framework "$framework" -output "$out/$name.xcframework" > /dev/null
  echo "xcframework: $name ($(du -sh "$out/$name.xcframework" | cut -f1))"
}

wrap "$engine"
# Every other dynamic framework the engine needs at run time (FFmpeg's
# AetherLib*, any other binary dependency built as a dynamic framework).
find "$products" -maxdepth 2 -type d -name '*.framework' ! -name 'VesperAetherEngine.framework' |
  while read -r framework; do
    binary="$framework/$(basename "$framework" .framework)"
    if [ -f "$binary" ] && file "$binary" | grep -q 'dynamically linked shared library'; then
      wrap "$framework"
    fi
  done

echo "Linked libraries of the engine:"
otool -L "$engine/VesperAetherEngine" | sed 1d | awk '{print "  " $1}'
rm -rf "$work"
