#!/usr/bin/env bash
# Builds the Quest APK. Used by GitHub Actions, and works the same on any Linux PC.
#
# Needs: Java 17+, Android SDK (ANDROID_HOME) with platforms;android-36,
# build-tools;36.1.0 and platform-tools. Downloads Godot, its export templates
# and the Meta Quest (OpenXR vendors) plugin on first run.
#
# Output: build/MonkeyGame.apk
set -euo pipefail

GODOT_VERSION="${GODOT_VERSION:-4.7.2}"
VENDORS_VERSION="${VENDORS_VERSION:-5.2.1}"
VERSION_CODE="${VERSION_CODE:-1}"
VERSION_NAME="${VERSION_NAME:-0.1.$VERSION_CODE}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CACHE="${GODOT_CACHE:-$HOME/.cache/monkeygame}"
TEMPLATE_DIR="$HOME/.local/share/godot/export_templates/${GODOT_VERSION}.stable"
GODOT_BIN="${GODOT_BIN:-$CACHE/Godot_v${GODOT_VERSION}-stable_linux.x86_64}"
RELEASES="https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}-stable"

: "${ANDROID_HOME:=${ANDROID_SDK_ROOT:-}}"
if [ -z "$ANDROID_HOME" ]; then
  echo "ANDROID_HOME is not set" >&2; exit 1
fi
JAVA_DIR="${JAVA_HOME:-$(dirname "$(dirname "$(readlink -f "$(command -v java)")")")}"

mkdir -p "$CACHE"

echo "== Godot ${GODOT_VERSION}"
if [ ! -x "$GODOT_BIN" ]; then
  curl -fsSL -o "$CACHE/godot.zip" "$RELEASES/Godot_v${GODOT_VERSION}-stable_linux.x86_64.zip"
  unzip -o -q "$CACHE/godot.zip" -d "$CACHE"
  rm "$CACHE/godot.zip"
  chmod +x "$GODOT_BIN"
fi

echo "== Android export templates"
if [ ! -f "$TEMPLATE_DIR/android_source.zip" ] || [ ! -f "$TEMPLATE_DIR/windows_release_x86_64.exe" ]; then
  mkdir -p "$TEMPLATE_DIR"
  curl -fsSL -o "$CACHE/templates.tpz" "$RELEASES/Godot_v${GODOT_VERSION}-stable_export_templates.tpz"
  unzip -o -q -j "$CACHE/templates.tpz" 'templates/android_*' 'templates/version.txt' \
    'templates/windows_release_x86_64.exe' 'templates/windows_release_x86_64_console.exe' \
    'templates/windows_debug_x86_64.exe' 'templates/windows_debug_x86_64_console.exe' \
    'templates/linux_release.x86_64' 'templates/linux_debug.x86_64' -d "$TEMPLATE_DIR"
  rm "$CACHE/templates.tpz"
fi

echo "== Meta Quest plugin (godot_openxr_vendors ${VENDORS_VERSION})"
if [ ! -f "$ROOT/addons/godotopenxrvendors/plugin.gdextension" ]; then
  curl -fsSL -o "$CACHE/vendors.zip" \
    "https://github.com/GodotVR/godot_openxr_vendors/releases/download/${VENDORS_VERSION}-stable/godotopenxrvendorsaddon.zip"
  rm -rf "$CACHE/vendors" && unzip -o -q "$CACHE/vendors.zip" -d "$CACHE/vendors"
  mkdir -p "$ROOT/addons"
  cp -r "$CACHE/vendors/asset/addons/godotopenxrvendors" "$ROOT/addons/"
fi

echo "== Android build template"
if [ "$(cat "$ROOT/android/.build_version" 2>/dev/null || true)" != "${GODOT_VERSION}.stable" ]; then
  rm -rf "$ROOT/android"
  mkdir -p "$ROOT/android/build"
  unzip -o -q "$TEMPLATE_DIR/android_source.zip" -d "$ROOT/android/build"
  echo -n "${GODOT_VERSION}.stable" > "$ROOT/android/.build_version"
  touch "$ROOT/android/build/.gdignore"
fi

echo "== Editor settings (SDK paths)"
SETTINGS_DIR="$HOME/.config/godot"
mkdir -p "$SETTINGS_DIR"
cat > "$SETTINGS_DIR/editor_settings-${GODOT_VERSION%.*}.tres" <<EOF
[gd_resource type="EditorSettings" format=3]

[resource]
export/android/android_sdk_path = "$ANDROID_HOME"
export/android/java_sdk_path = "$JAVA_DIR"
export/android/shutdown_adb_on_exit = false
EOF

if [ -n "${SERVER_URL:-}" ]; then
  echo "== Server address: ${SERVER_URL}"
  sed -i "s|^const URL := .*|const URL := \"${SERVER_URL}\"|" "$ROOT/scripts/server_config.gd"
fi

if [ -n "${ACCESSORIES_URL:-}" ]; then
  echo "== Accessories list: ${ACCESSORIES_URL}"
  sed -i "s|^const ACCESSORIES_URL := .*|const ACCESSORIES_URL := \"${ACCESSORIES_URL}\"|" "$ROOT/scripts/server_config.gd"
fi

echo "== Version ${VERSION_NAME} (code ${VERSION_CODE})"
sed -i \
  -e "s/^version\/code=.*/version\/code=${VERSION_CODE}/" \
  -e "s/^version\/name=.*/version\/name=\"${VERSION_NAME}\"/" \
  "$ROOT/export_presets.cfg"

# Same key every build, so a new APK installs over the old one on the headset.
export GODOT_ANDROID_KEYSTORE_RELEASE_PATH="$ROOT/tools/sideload.keystore"
export GODOT_ANDROID_KEYSTORE_RELEASE_USER="monkeygame"
export GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD="monkeygame"

echo "== Import"
cd "$ROOT"
# Godot can crash while shutting down after a first import (the plugin unloading).
# The import itself has finished by then, so a non-zero exit here is not fatal.
"$GODOT_BIN" --headless --import || echo "(import exited with $?, continuing)"

echo "== Export"
mkdir -p build
rm -f build/MonkeyGame.apk
"$GODOT_BIN" --headless --export-release "Quest" "$ROOT/build/MonkeyGame.apk" || echo "(export exited with $?)"

if [ ! -s build/MonkeyGame.apk ]; then
  echo "Export failed: no APK produced" >&2
  exit 1
fi
ls -la build/MonkeyGame.apk

echo "== Export PC client (Windows + Linux)"
mkdir -p build/pc
rm -f build/pc/*
"$GODOT_BIN" --headless --export-release "PC Windows" "$ROOT/build/pc/MonkeyGame.exe" || echo "(export exited with $?)"
"$GODOT_BIN" --headless --export-release "PC Linux" "$ROOT/build/pc/MonkeyGame.x86_64" || echo "(export exited with $?)"
for f in build/pc/MonkeyGame.exe build/pc/MonkeyGame.x86_64; do
  if [ ! -s "$f" ]; then echo "PC export failed: $f missing" >&2; exit 1; fi
done
(cd build/pc && rm -f ../MonkeyGame-PC-Windows.zip ../MonkeyGame-PC-Linux.zip \
  && zip -q ../MonkeyGame-PC-Windows.zip MonkeyGame.exe \
  && chmod +x MonkeyGame.x86_64 && zip -q ../MonkeyGame-PC-Linux.zip MonkeyGame.x86_64)
ls -la build/MonkeyGame-PC-*.zip
echo "Done: build/MonkeyGame.apk, build/MonkeyGame-PC-Windows.zip, build/MonkeyGame-PC-Linux.zip"
