#!/bin/sh
# Writes build/appcast.xml, which tells installed copies about the DMG that build-dmg.sh made.
# Needs VERSION, and the private key from make-signing-keys.sh in SPARKLE_PRIVATE_KEY.
# Set NOTES to a Markdown file to show it in the update window, and DOWNLOADS to where the DMG will be, if not on GitHub.
set -eu
cd "$(dirname "$0")/.."

downloads="${DOWNLOADS:-https://github.com/jamsinclair/yakku/releases/download/v$VERSION/}"
folder=build/appcast
rm -rf "$folder"
mkdir -p "$folder"
cp "build/Yakku-$VERSION.dmg" "$folder/"
# Sparkle finds the notes by their name.
if [ -s "${NOTES:-}" ]; then cp "$NOTES" "$folder/Yakku-$VERSION.md"; fi
printf '%s' "$SPARKLE_PRIVATE_KEY" | .build/artifacts/sparkle/Sparkle/bin/generate_appcast --ed-key-file - \
    --download-url-prefix "$downloads" --embed-release-notes \
    --full-release-notes-url https://github.com/jamsinclair/yakku/releases -o build/appcast.xml "$folder"
# Without a signature, every installed copy would refuse the update.
grep -q 'sparkle:edSignature=' build/appcast.xml || { echo "The update is not signed." >&2; exit 1; }
rm -rf "$folder"
echo "Built build/appcast.xml"
