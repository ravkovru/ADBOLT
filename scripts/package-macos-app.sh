#!/usr/bin/env bash
set -euo pipefail

project_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
output_dir="$project_dir/outputs"
scratch_dir="$project_dir/.build/adbolt-release"
release_dir="$scratch_dir/out/Products/Release"
staging_dir="$(mktemp -d "${TMPDIR:-/tmp}/adbolt-macos-package.XXXXXX")"
trap 'rm -rf "$staging_dir"' EXIT
app_dir="$staging_dir/ADBOLT.app"
swift_home="$staging_dir/swift-home"
mkdir -p "$swift_home"

cd "$project_dir"
apk="$project_dir/Sources/ADBOLT/Resources/CleanYourTV-v3.6.0.apk"
manifest="$project_dir/Sources/ADBOLT/Resources/CleanYourTV-manifest.json"
if [[ ! -f "$apk" || ! -f "$manifest" ]]; then
  echo 'Embedded CleanYourTV APK is missing. Run ./scripts/build-cleanyourtv.sh first.' >&2
  exit 2
fi
expected_sha="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["sha256"])' "$manifest")"
actual_sha="$(shasum -a 256 "$apk" | awk '{print $1}')"
if [[ "$actual_sha" != "$expected_sha" ]]; then
  echo 'Embedded CleanYourTV APK does not match its SHA-256 manifest. Rebuild it with ./scripts/build-cleanyourtv.sh.' >&2
  exit 3
fi
HOME="$swift_home" swift build -c release --disable-sandbox --scratch-path "$scratch_dir" \
  --cache-path "$swift_home/cache" --config-path "$swift_home/config" --security-path "$swift_home/security"
resource_bundle="$release_dir/ADBOLT_ADBOLT.bundle"
executable="$release_dir/ADBOLT"
if [[ ! -x "$executable" || ! -d "$resource_bundle" ]]; then
  echo 'Release executable or embedded resources were not produced.' >&2
  exit 2
fi

rm -rf "$app_dir"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources"
cp "$executable" "$app_dir/Contents/MacOS/ADBOLT"
cp -R "$resource_bundle" "$app_dir/Contents/Resources/ADBOLT_ADBOLT.bundle"
cp "$project_dir/Sources/ADBOLT/Resources/ADBOLT.icns" "$app_dir/Contents/Resources/ADBOLT.icns"
cat > "$app_dir/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>ADBOLT</string>
<key>CFBundleIdentifier</key><string>com.ravicom.adbolt</string>
<key>CFBundleName</key><string>ADBOLT</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.2.0</string>
<key>CFBundleVersion</key><string>2</string>
<key>CFBundleIconFile</key><string>ADBOLT.icns</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
# Remove Finder/File Provider metadata inherited from the shared workspace before signing.
xattr -cr "$app_dir" 2>/dev/null || true
xattr -dr 'com.apple.FinderInfo' "$app_dir" 2>/dev/null || true
xattr -dr 'com.apple.fileprovider.fpfs#P' "$app_dir" 2>/dev/null || true
codesign --force --deep --sign - "$app_dir"
codesign --verify --deep --strict "$app_dir"
mkdir -p "$output_dir"
rm -f "$output_dir/ADBOLT-macOS-arm64.zip"
ditto -c -k --keepParent "$app_dir" "$output_dir/ADBOLT-macOS-arm64.zip"
echo 'The verified ADBOLT.app is inside the archive.'
echo "Archive: $output_dir/ADBOLT-macOS-arm64.zip"
echo "Embedded CleanYourTV and ADBOLT design resources: $resource_bundle"
