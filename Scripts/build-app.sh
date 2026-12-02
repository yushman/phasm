#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

CONFIG="release"
DEV=0
INSTALL=1
INSTALL_EXPLICIT=0
OUT_DIR="$REPO_ROOT/dist"
USE_XCODEBUILD="${PHASM_USE_XCODEBUILD:-auto}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --debug)
            CONFIG="debug"
            shift
            ;;
        --release)
            CONFIG="release"
            shift
            ;;
        --dev)
            DEV=1
            shift
            ;;
        --no-install)
            INSTALL=0
            INSTALL_EXPLICIT=1
            shift
            ;;
        --install)
            INSTALL=1
            INSTALL_EXPLICIT=1
            shift
            ;;
        --xcodebuild)
            USE_XCODEBUILD=1
            shift
            ;;
        --out)
            if [[ $# -lt 2 ]]; then
                echo "error: --out requires a directory argument" >&2
                exit 1
            fi
            OUT_DIR="$2"
            shift 2
            ;;
        -h|--help)
            echo "Usage: $(basename "$0") [--debug|--release] [--dev] [--install|--no-install] [--xcodebuild] [--out <dir>]"
            exit 0
            ;;
        *)
            echo "error: unknown option: $1" >&2
            exit 1
            ;;
    esac
done

if [[ "$DEV" -eq 1 && "$INSTALL_EXPLICIT" -eq 0 ]]; then
    INSTALL=0
fi

cd "$REPO_ROOT"

if [[ "$USE_XCODEBUILD" == "1" ]]; then
    if ! xcodebuild -version >/dev/null 2>&1; then
        echo "error: --xcodebuild requested, but full Xcode is not available" >&2
        exit 1
    fi
    BUILD_TOOL="xcodebuild"
elif [[ "$USE_XCODEBUILD" == "0" ]]; then
    BUILD_TOOL="swift"
else
    if xcodebuild -version >/dev/null 2>&1; then
        BUILD_TOOL="xcodebuild"
    else
        BUILD_TOOL="swift"
        echo "note: full Xcode not found; falling back to swift build (resource bundles may not resolve on other Macs)"
    fi
fi

if [[ "$BUILD_TOOL" == "xcodebuild" ]]; then
    if [[ "$CONFIG" == "debug" ]]; then
        XCODE_CONFIG="Debug"
    else
        XCODE_CONFIG="Release"
    fi
    DERIVED_DATA_DIR="$REPO_ROOT/.build/xcode-derived-data"
    ARCH="$(uname -m)"
    DESTINATION="platform=macOS,arch=$ARCH"

    xcodebuild \
        -scheme PhasmApp \
        -configuration "$XCODE_CONFIG" \
        -destination "$DESTINATION" \
        -derivedDataPath "$DERIVED_DATA_DIR" \
        CODE_SIGNING_ALLOWED=NO \
        build

    xcodebuild \
        -scheme phasm \
        -configuration "$XCODE_CONFIG" \
        -destination "$DESTINATION" \
        -derivedDataPath "$DERIVED_DATA_DIR" \
        CODE_SIGNING_ALLOWED=NO \
        build

    BIN_DIR="$DERIVED_DATA_DIR/Build/Products/$XCODE_CONFIG"
else
    swift build -c "$CONFIG" --disable-sandbox
    BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path --disable-sandbox)"
fi

if [[ "$DEV" -eq 1 ]]; then
    APP_NAME="Phasm-Dev.app"
else
    APP_NAME="Phasm.app"
fi

APP_BUNDLE="$OUT_DIR/$APP_NAME"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_DIR/PhasmApp" "$MACOS_DIR/PhasmApp"
cp "$BIN_DIR/phasm" "$MACOS_DIR/phasm"
cp "$REPO_ROOT/Packaging/Info.plist" "$CONTENTS_DIR/Info.plist"
if [[ "$DEV" -eq 1 ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier dev.phasm.app.dev" "$CONTENTS_DIR/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName Phasm Dev" "$CONTENTS_DIR/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleName Phasm Dev" "$CONTENTS_DIR/Info.plist"
fi
printf 'APPL????' > "$CONTENTS_DIR/PkgInfo"

shopt -s nullglob
for bundle in "$BIN_DIR"/*.bundle; do
    cp -R "$bundle" "$RESOURCES_DIR/"
done
shopt -u nullglob

if [[ -d "$REPO_ROOT/docs/cookbook" ]]; then
    mkdir -p "$RESOURCES_DIR/Cookbook"
    shopt -s nullglob
    for doc in "$REPO_ROOT/docs/cookbook"/*.md; do
        cp "$doc" "$RESOURCES_DIR/Cookbook/"
    done
    shopt -u nullglob
fi

ICON_PNG="$REPO_ROOT/Packaging/AppIcon.png"
ICON_ICNS="$REPO_ROOT/Packaging/AppIcon.icns"

if [[ -f "$ICON_PNG" ]] && [[ ! -f "$ICON_ICNS" || "$ICON_PNG" -nt "$ICON_ICNS" ]]; then
    "$SCRIPT_DIR/make-icns.sh" "$ICON_PNG" "$ICON_ICNS"
fi

if [[ -f "$ICON_ICNS" ]]; then
    cp "$ICON_ICNS" "$RESOURCES_DIR/AppIcon.icns"
else
    /usr/libexec/PlistBuddy -c "Delete :CFBundleIconFile" "$CONTENTS_DIR/Info.plist" >/dev/null 2>&1 || true
    echo "note: no app icon found; place Packaging/AppIcon.png or Packaging/AppIcon.icns and rebuild to include an icon"
fi

chmod -R u+w "$APP_BUNDLE"
xattr -cr "$APP_BUNDLE"
codesign --force --deep --sign - "$APP_BUNDLE"
echo "Built $APP_BUNDLE"

if [[ "$INSTALL" -eq 1 ]]; then
    rm -rf "/Applications/$APP_NAME"
    ditto "$APP_BUNDLE" "/Applications/$APP_NAME"
    touch "/Applications/$APP_NAME"
    echo "Installed /Applications/$APP_NAME"
fi
