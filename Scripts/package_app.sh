#!/bin/zsh
# Build and package DaveTheDiverSaveEditor.app using Command Line Tools / swiftc
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BUILD_DIR="$REPO_DIR/App/build"
APP_BUNDLE="$APP_BUILD_DIR/DaveTheDiverSaveEditor.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"

echo "▸ Building DaveSaveCore with SwiftPM..."
swift build --package-path "$REPO_DIR"

echo "▸ Preparing app bundle structure..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS" "$RESOURCES"

echo "▸ Compiling app icon..."
ICONSET_TMP="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET_TMP"
cp "$REPO_DIR/App/Sources/Assets.xcassets/AppIcon.appiconset"/*.png "$ICONSET_TMP/"
iconutil -c icns "$ICONSET_TMP" -o "$RESOURCES/AppIcon.icns"
rm -rf "$(dirname "$ICONSET_TMP")"

echo "▸ Generating localized strings..."
python3 -c '
import os, sys, json

repo_dir = "'"$REPO_DIR"'"
resources = "'"$RESOURCES"'"
xcstrings_path = os.path.join(repo_dir, "App", "Sources", "Localizable.xcstrings")
with open(xcstrings_path) as f:
    xcdata = json.load(f)

source_lang = xcdata.get("sourceLanguage", "en")
strings_dict = xcdata.get("strings", {})

def escape_str(s):
    return s.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n").replace("\r", "\\r")

langs = {"en", "ko", "zh-Hans", "zh-Hant"}
for lang in langs:
    lproj = os.path.join(resources, f"{lang}.lproj")
    os.makedirs(lproj, exist_ok=True)
    lines = []
    for k, item in strings_dict.items():
        locs = item.get("localizations", {})
        val = k
        if lang in locs and "stringUnit" in locs[lang]:
            val = locs[lang]["stringUnit"]["value"]
        elif lang != source_lang:
            continue
        lines.append(f"\"{escape_str(k)}\" = \"{escape_str(val)}\";")
    
    with open(os.path.join(lproj, "Localizable.strings"), "w", encoding="utf-8") as out:
        out.write("\n".join(lines) + "\n")
'
cp "$REPO_DIR/App/Sources/Localizable.xcstrings" "$RESOURCES/"

echo "▸ Copying resource bundles..."
BUNDLE_SRC="$REPO_DIR/.build/arm64-apple-macosx/debug/DaveSaveCore_DaveSaveCore.bundle"
if [[ -d "$BUNDLE_SRC" ]]; then
    cp -R "$BUNDLE_SRC" "$RESOURCES/"
fi

echo "▸ Generating Info.plist & PkgInfo..."
python3 -c '
import plistlib, os

info_plist = {
    "CFBundleDevelopmentRegion": "en",
    "CFBundleDisplayName": "DiveSaveEd",
    "CFBundleExecutable": "DaveTheDiverSaveEditor",
    "CFBundleIconFile": "AppIcon",
    "CFBundleIdentifier": "app.davethediver.saveeditor",
    "CFBundleInfoDictionaryVersion": "6.0",
    "CFBundleName": "DaveTheDiverSaveEditor",
    "CFBundlePackageType": "APPL",
    "CFBundleShortVersionString": "1.0.1",
    "CFBundleVersion": "1",
    "LSApplicationCategoryType": "public.app-category.utilities",
    "LSMinimumSystemVersion": "14.0",
    "NSHighResolutionCapable": True,
    "NSHumanReadableCopyright": "MIT License."
}
with open("'"$CONTENTS"'/Info.plist", "wb") as f:
    plistlib.dump(info_plist, f)
'
echo -n "APPL????" > "$CONTENTS/PkgInfo"

echo "▸ Compiling Swift binary..."
SWIFT_FILES=(${(f)"$(find "$REPO_DIR/App/Sources" -name '*.swift')"})
OBJ_FILES=(${(f)"$(find "$REPO_DIR/.build/arm64-apple-macosx/debug/DaveSaveCore.build" -name '*.swift.o')"})

swiftc \
    -target arm64-apple-macos14.0 \
    -I "$REPO_DIR/.build/arm64-apple-macosx/debug/Modules" \
    "${OBJ_FILES[@]}" \
    -lsqlite3 \
    "${SWIFT_FILES[@]}" \
    -o "$MACOS/DaveTheDiverSaveEditor"

echo "▸ Code signing..."
codesign --force --deep --sign - \
    --entitlements "$REPO_DIR/App/DaveTheDiverSaveEditor.entitlements" \
    "$APP_BUNDLE"

echo "✓ Successfully packaged: $APP_BUNDLE"
