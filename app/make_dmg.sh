#!/bin/bash
#
# Emballe Monitor Mac.app dans une image disque d'installation : l'app et un
# lien vers /Applications, a glisser l'une sur l'autre.
#
# Signature ad-hoc, pas de notarisation : sur un autre Mac, Gatekeeper
# refuse la premiere ouverture (clic droit > Ouvrir, ou Reglages Systeme >
# Confidentialite et securite > Ouvrir quand meme).
set -euo pipefail

cd "$(dirname "$0")"

APP="Monitor Mac.app"

./make_app.sh

VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")
DMG="Monitor-Mac-${VERSION}.dmg"

# Dossier de preparation : le contenu exact de l'image. Toujours nettoye.
PREPA="$(mktemp -d)/Monitor Mac"
trap 'rm -rf "$(dirname "$PREPA")"' EXIT
mkdir "$PREPA"
# ditto garde les attributs et la signature du bundle.
ditto "$APP" "$PREPA/$APP"
ln -s /Applications "$PREPA/Applications"

rm -f "$DMG"
hdiutil create -volname "Monitor Mac" -srcfolder "$PREPA" \
    -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$DMG" >/dev/null

hdiutil verify "$DMG" >/dev/null

echo "OK : $(pwd)/$DMG"
