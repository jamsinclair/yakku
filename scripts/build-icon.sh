#!/bin/sh
# Builds Support/Icon/AppIcon.icns from app-icon.svg. Needs rsvg-convert, from `brew install librsvg`.
set -eu
cd "$(dirname "$0")/../Support/Icon"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir "$work/AppIcon.iconset"
for size in 16 32 128 256 512; do
    rsvg-convert -w "$size" app-icon.svg -o "$work/AppIcon.iconset/icon_${size}x${size}.png"
    rsvg-convert -w "$((size * 2))" app-icon.svg -o "$work/AppIcon.iconset/icon_${size}x${size}@2x.png"
done
iconutil --convert icns --output AppIcon.icns "$work/AppIcon.iconset"
echo "Built Support/Icon/AppIcon.icns"
