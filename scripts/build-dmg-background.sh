#!/bin/sh
# Builds Support/DMG/background.tiff from background.svg. Needs rsvg-convert, from `brew install librsvg`.
set -eu
cd "$(dirname "$0")/../Support/DMG"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
rsvg-convert -w 640 background.svg -o "$work/background.png"
rsvg-convert -w 1280 background.svg -o "$work/background@2x.png"
# One file with both sizes, so it is sharp on Retina displays too.
tiffutil -cathidpicheck "$work/background.png" "$work/background@2x.png" -out background.tiff
echo "Built Support/DMG/background.tiff"
