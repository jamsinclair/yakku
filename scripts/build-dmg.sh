#!/bin/sh
# Builds the app and packs it into build/Yakku-<version>.dmg, to share it. Takes the same settings as build-app.sh.
# This does not notarize it, so macOS blocks a downloaded copy until the user allows it. The README has the steps, and so
# does the background of the DMG window.
# Finder lays out that window, so it opens for a moment. macOS may first ask to let your terminal control Finder.
set -eu
cd "$(dirname "$0")/.."

# Finder tells disks apart by name, so it would lay out the wrong one.
if [ -e /Volumes/Yakku ]; then
    echo "Another Yakku disk is open. Eject it in Finder, then try again." >&2
    exit 1
fi

./scripts/build-app.sh

version="$(plutil -extract CFBundleShortVersionString raw build/Yakku.app/Contents/Info.plist)"
dmg="build/Yakku-$version.dmg"
stage=build/dmg
rm -rf "$stage"
mkdir -p "$stage"
ditto build/Yakku.app "$stage/Yakku.app"
ln -s /Applications "$stage/Applications"

if [ -z "${SIGN_IDENTITY:-}" ]; then
    # Signed again without the pinned requirement from build-app.sh, which is for local development only.
    # With it, any app that uses the same bundle ID would get the permissions the user gave Yakku.
    codesign --force --sign - "$stage/Yakku.app"
fi
codesign --verify --deep --strict "$stage/Yakku.app"

mkdir "$stage/.background"
cp Support/DMG/background.tiff "$stage/.background/background.tiff"

# Finder keeps the layout in a .DS_Store on the disk, so the disk has to be writable first and compressed after.
writable=build/dmg-writable.dmg
hdiutil create -volname Yakku -srcfolder "$stage" -fs HFS+ -format UDRW -ov "$writable"
volume="$(hdiutil attach "$writable" -readwrite -noverify -noautoopen | sed -n 's|.*\(/Volumes/.*\)|\1|p')"
trap 'hdiutil detach "$volume" -force -quiet || true; rm -f "$writable"' EXIT
osascript - "$volume" <<'EOF'
on run arguments
    set volumePath to item 1 of arguments
    set theVolume to POSIX file volumePath as alias
    set thePicture to POSIX file (volumePath & "/.background/background.tiff") as alias
    tell application "Finder"
        open theVolume
        set theWindow to container window of theVolume
        set current view of theWindow to icon view
        set toolbar visible of theWindow to false
        set statusbar visible of theWindow to false
        -- The size of background.svg, plus 28 points for the title bar.
        set bounds of theWindow to {200, 120, 840, 628}
        set theOptions to icon view options of theWindow
        set arrangement of theOptions to not arranged
        set icon size of theOptions to 112
        set text size of theOptions to 13
        set background picture of theOptions to thePicture
        set position of item "Yakku.app" of theVolume to {170, 130}
        set position of item "Applications" of theVolume to {470, 130}
        update theVolume without registering applications
        delay 1
        close theWindow
    end tell
end run
EOF
# Finder writes the layout a little after the window closes.
tries=0
until grep -aq background.tiff "$volume/.DS_Store" 2>/dev/null; do
    tries=$((tries + 1))
    if [ "$tries" -gt 20 ]; then
        echo "Finder did not save the layout of the DMG window." >&2
        exit 1
    fi
    sleep 0.5
done
sync
hdiutil detach "$volume"
trap 'rm -f "$writable"' EXIT
hdiutil convert "$writable" -format UDZO -ov -o "$dmg"
# Only with a certificate from Apple. macOS checks a signed DMG when it is opened, and warns about any other certificate.
case "${SIGN_IDENTITY:-}" in
    "Developer ID"*) codesign --force --sign "$SIGN_IDENTITY" "$dmg" ;;
esac
rm -rf "$stage"
echo "Built $dmg"
