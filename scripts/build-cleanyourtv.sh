#!/usr/bin/env bash
set -euo pipefail

source_repo='https://github.com/Gathin23/cleanyourtv.git'
source_tag='v3.6.0'
source_commit='f63a1ebcdcd63aae1ec1b6f62aa4d2a6858c116b'
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
resource_dir="$script_dir/Sources/ADBOLT/Resources"
sdk_root="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"

if [[ -z "$sdk_root" || ! -f "$sdk_root/platforms/android-34/android.jar" ]]; then
  echo 'Android SDK Platform 34 is required. Install it using the official Android SDK Manager, then set ANDROID_SDK_ROOT.' >&2
  exit 2
fi
if [[ -z "${JAVA_HOME:-}" || ! -x "$JAVA_HOME/bin/java" ]]; then
  echo 'JDK 17 is required. Set JAVA_HOME to the official OpenJDK 17 installation.' >&2
  exit 2
fi
if [[ "$("$JAVA_HOME/bin/java" -version 2>&1 | head -n 1)" != *'17.'* ]]; then
  echo 'This source build requires JDK 17.' >&2
  exit 2
fi

build_root="$(mktemp -d "${TMPDIR:-/tmp}/adbolt-cleanyourtv.XXXXXX")"
trap 'rm -rf "$build_root"' EXIT

git clone --quiet --filter=blob:none --sparse --depth 1 --branch "$source_tag" "$source_repo" "$build_root/source"
git -C "$build_root/source" sparse-checkout set launcher
actual_commit="$(git -C "$build_root/source" rev-parse HEAD)"
if [[ "$actual_commit" != "$source_commit" ]]; then
  echo "CleanYourTV source pin mismatch: expected $source_commit, got $actual_commit" >&2
  exit 3
fi

(
  cd "$build_root/source/launcher"
  ANDROID_HOME="$sdk_root" ANDROID_SDK_ROOT="$sdk_root" \
    ANDROID_USER_HOME="$build_root/android-home" \
    ./gradlew --no-daemon testReleaseUnitTest lintRelease assembleRelease
)

apk_source="$build_root/source/launcher/app/build/outputs/apk/release/app-release.apk"
apk_target="$resource_dir/CleanYourTV-v3.6.0.apk"
mkdir -p "$resource_dir" "$build_root/android-home"
cp "$apk_source" "$apk_target"
sha256="$(shasum -a 256 "$apk_target" | awk '{print $1}')"
apksigner="$(find "$sdk_root/build-tools" -mindepth 2 -maxdepth 2 -type f -name apksigner -print | sort -V | tail -n 1)"
if [[ -z "$apksigner" ]]; then
  echo 'Android SDK Build Tools with apksigner are required to record the embedded APK signing certificate.' >&2
  exit 4
fi
certificate="$("$apksigner" verify --print-certs "$apk_target" 2>/dev/null | sed -n 's/.*certificate SHA-256 digest: //p' | head -n 1)"
if [[ -z "$certificate" ]]; then
  echo 'Could not verify the APK signature.' >&2
  exit 5
fi

python3 - "$resource_dir/CleanYourTV-manifest.json" "$sha256" "$certificate" <<'PY'
import json, pathlib, sys
path = pathlib.Path(sys.argv[1])
manifest = json.loads(path.read_text(encoding='utf-8'))
manifest['sha256'] = sys.argv[2]
manifest['certificateSHA256'] = sys.argv[3]
path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
PY

echo "Embedded APK built from $source_tag ($source_commit)"
echo "APK: $apk_target"
echo "SHA-256: $sha256"
echo 'Next build ADBOLT with: swift build -c release'
