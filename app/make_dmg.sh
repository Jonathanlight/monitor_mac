#!/bin/bash
#
# Emballe Monitor Mac.app dans une image disque d'installation : l'app et un
# lien vers /Applications, a glisser l'une sur l'autre.
#
# Signee Developer ID et notarisee quand le trousseau le permet : elle
# s'ouvre alors sans avertissement sur n'importe quel Mac. Sinon (ad-hoc),
# Gatekeeper refuse la premiere ouverture (clic droit > Ouvrir).
set -euo pipefail

cd "$(dirname "$0")"

APP="Monitor Mac.app"

./make_app.sh

VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")
DMG="Monitor-Mac-${VERSION}.dmg"

# Notarisation : seulement pour une app signee Developer ID. Le profil du
# trousseau se cree une fois avec `xcrun notarytool store-credentials`.
IDENTITE=$(codesign -dvv "$APP" 2>&1 | awk -F'=' '/^Authority=Developer ID Application/ && !v { v = $2 } END { print v }')
PROFIL="${NOTARY_PROFILE:-monitor-mac}"
NOTARISER=0
if [ -z "$IDENTITE" ]; then
    echo "Non notarisée : l'app n'est pas signée Developer ID."
elif ! xcrun notarytool history --keychain-profile "$PROFIL" >/dev/null 2>&1; then
    echo "Profil de notarisation « $PROFIL » absent du trousseau. Le créer avec :" >&2
    echo "  xcrun notarytool store-credentials $PROFIL --apple-id <e-mail> --team-id <équipe>" >&2
    exit 1
else
    NOTARISER=1
fi

# Dossier de preparation : le contenu exact de l'image. Toujours nettoye.
TEMP="$(mktemp -d)"
trap 'rm -rf "$TEMP"' EXIT

# L'app d'abord, pour que son ticket la suive une fois copiee hors de
# l'image (ouverture hors ligne comprise). stapler echoue si Apple refuse.
if [ "$NOTARISER" = 1 ]; then
    ditto -c -k --keepParent "$APP" "$TEMP/app.zip"
    xcrun notarytool submit "$TEMP/app.zip" --keychain-profile "$PROFIL" --wait
    xcrun stapler staple "$APP"
fi

PREPA="$TEMP/Monitor Mac"
mkdir "$PREPA"
# ditto garde les attributs et la signature du bundle.
ditto "$APP" "$PREPA/$APP"
ln -s /Applications "$PREPA/Applications"

rm -f "$DMG"
hdiutil create -volname "Monitor Mac" -srcfolder "$PREPA" \
    -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$DMG" >/dev/null

hdiutil verify "$DMG" >/dev/null

if [ "$NOTARISER" = 1 ]; then
    codesign --force --timestamp --sign "$IDENTITE" "$DMG"
    xcrun notarytool submit "$DMG" --keychain-profile "$PROFIL" --wait
    xcrun stapler staple "$DMG"
    spctl -a -vv -t open --context context:primary-signature "$DMG"
fi

echo "OK : $(pwd)/$DMG"
