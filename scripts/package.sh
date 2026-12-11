#!/bin/bash
# Build build/Rozmova.app and build/Rozmova.dmg. Used by the release workflow and
# works locally too: ./scripts/package.sh [version]
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-}"
if [ -z "$VERSION" ]; then
    VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)"
fi

swift build -c release --product Rozmova
BIN="$(swift build -c release --product Rozmova --show-bin-path)/Rozmova"

APP=build/Rozmova.app
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Rozmova"
cp Info.plist "$APP/Contents/Info.plist"
cp -R Resources/en.lproj Resources/uk.lproj Resources/mark.wav Resources/Fonts "$APP/Contents/Resources/"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
./scripts/make-icon.sh "$APP/Contents/Resources/AppIcon.icns"

# Ad-hoc unless an identity is given; a Developer ID would also need notarization. The in-app
# updater refuses ad-hoc builds: for a release made by hand, set ROZMOVA_SIGN_IDENTITY.
codesign --force --sign "${ROZMOVA_SIGN_IDENTITY:--}" "$APP"

# The disk image: the app and a shortcut to Applications to drag it onto.
STAGE=build/dmg
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Rozmova" -srcfolder "$STAGE" -ov -format UDZO build/Rozmova.dmg
echo "Built: build/Rozmova.dmg ($VERSION)"
