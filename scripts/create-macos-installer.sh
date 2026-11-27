#!/usr/bin/env bash
set -euo pipefail

project_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
output_dir="$project_dir/outputs"
staging_dir="$(mktemp -d "${TMPDIR:-/tmp}/adbolt-dmg.XXXXXX")"
trap 'hdiutil detach "$mount_point" -quiet >/dev/null 2>&1 || true; rm -rf "$staging_dir"' EXIT
mount_point="$staging_dir/mount"
mkdir -p "$mount_point"

"$project_dir/scripts/package-macos-app.sh"
archive="$output_dir/ADBOLT-macOS-arm64.zip"
app_stage="$staging_dir/unpacked"
mkdir -p "$app_stage"
ditto -x -k "$archive" "$app_stage"
app_source="$app_stage/ADBOLT.app"
if [[ ! -d "$app_source" ]]; then
  echo 'ADBOLT.app was not found in the application archive.' >&2
  exit 2
fi
codesign --verify --deep --strict "$app_source"

image_root="$staging_dir/image"
mkdir -p "$image_root"
ditto "$app_source" "$image_root/ADBOLT.app"
ln -s /Applications "$image_root/Applications"
image_path="$output_dir/ADBOLT-Installer-macOS-arm64.dmg"
rm -f "$image_path"
hdiutil create -volname 'ADBOLT Installer' -srcfolder "$image_root" -ov -format UDZO "$image_path"
hdiutil verify "$image_path"

echo "Installer image: $image_path"
echo 'Open the image and drag ADBOLT.app onto Applications.'
