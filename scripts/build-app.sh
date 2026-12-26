#!/bin/sh
# Builds build/Yakku.app. Set SIGN_IDENTITY to sign with a real certificate.
# Set CONFIG=debug for faster rebuilds while developing. Debug code runs slower, so use the default,
# release, for real meetings or to judge caption speed.
# Set VERSION=1.2.3 to use that version instead of the one in Info.plist. Releases take it from their tag.
set -eu
cd "$(dirname "$0")/.."

config="${CONFIG:-release}"
swift build -c "$config"
# Assembled separately and swapped in, so a copy that is running keeps working until it is restarted.
app=build/new/Yakku.app
rm -rf build/new
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks" "$app/Contents/Resources"
cp Support/Info.plist "$app/Contents/Info.plist"
if [ -n "${VERSION:-}" ]; then
    plutil -replace CFBundleShortVersionString -string "$VERSION" "$app/Contents/Info.plist"
    plutil -replace CFBundleVersion -string "$VERSION" "$app/Contents/Info.plist"
fi
cp -R Support/Licenses "$app/Contents/Resources/Licenses"
cp Support/Icon/AppIcon.icns Support/Icon/menu-bar.svg Support/Icon/menu-bar-listening.svg "$app/Contents/Resources/"
products="$(swift build -c "$config" --show-bin-path)"
cp "$products/LiveTranslate" "$app/Contents/MacOS/Yakku"
cp -R "$products/llama.framework" "$app/Contents/Frameworks/llama.framework"

# The framework has to be signed before the app around it.
if [ -n "${SIGN_IDENTITY:-}" ]; then
    codesign --force --options runtime --sign "$SIGN_IDENTITY" "$app/Contents/Frameworks/llama.framework"
    # The hardened runtime blocks the microphone without this entitlement.
    codesign --force --options runtime --entitlements Support/LiveTranslate.entitlements --sign "$SIGN_IDENTITY" "$app"
else
    codesign --force --sign - "$app/Contents/Frameworks/llama.framework"
    # An ad-hoc signature changes with every build, and macOS would forget the audio permission each time.
    # Pinning the requirement to the bundle ID keeps it.
    # For local development only.
    codesign --force --sign - \
        --requirements '=designated => identifier "tokyo.jamie.Yakku"' "$app"
fi
rm -rf build/Yakku.app
mv "$app" build/Yakku.app
# Not rmdir, because Finder may have left a .DS_Store in it.
rm -rf build/new
echo "Built build/Yakku.app ($config)"
