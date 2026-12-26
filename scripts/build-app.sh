#!/bin/sh
# Builds build/Yakku.app. Set SIGN_IDENTITY to sign with a real certificate.
# Set CONFIG=debug for faster rebuilds while developing. Debug code runs slower, so use the default,
# release, for real meetings or to judge caption speed.
# Set VERSION=1.2.3 to use that version instead of the one in Info.plist. Releases take it from their tag.
# Only a build with VERSION set updates itself. Any other would be replaced by the latest release.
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
else
    plutil -remove SUFeedURL "$app/Contents/Info.plist"
fi
cp -R Support/Licenses "$app/Contents/Resources/Licenses"
cp Support/Icon/AppIcon.icns Support/Icon/menu-bar.svg Support/Icon/menu-bar-listening.svg "$app/Contents/Resources/"
products="$(swift build -c "$config" --show-bin-path)"
cp "$products/LiveTranslate" "$app/Contents/MacOS/Yakku"
cp -R "$products/llama.framework" "$app/Contents/Frameworks/llama.framework"
cp -R "$products/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
sparkle="$app/Contents/Frameworks/Sparkle.framework"
# Only sandboxed apps need these.
rm -rf "$sparkle/XPCServices" "$sparkle/Versions/B/XPCServices"

# Notarizing needs the hardened runtime. With any other certificate it would stop the app loading its frameworks.
case "${SIGN_IDENTITY:-}" in
    "Developer ID"*) hardened=1 ;;
    *) hardened= ;;
esac
# What is inside has to be signed before what is around it.
for code in "$sparkle/Versions/B/Autoupdate" "$sparkle/Versions/B/Updater.app" "$sparkle" "$app/Contents/Frameworks/llama.framework"; do
    codesign --force ${hardened:+--options runtime} --sign "${SIGN_IDENTITY:--}" "$code"
done
if [ -n "$hardened" ]; then
    # The hardened runtime blocks the microphone without this entitlement.
    codesign --force --options runtime --entitlements Support/LiveTranslate.entitlements --sign "$SIGN_IDENTITY" "$app"
elif [ -n "${SIGN_IDENTITY:-}" ]; then
    codesign --force --sign "$SIGN_IDENTITY" "$app"
else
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
