#!/bin/bash
#
# Ecrit appcast.xml a la racine du depot : la fiche que lisent les copies
# installees de Monitor Mac pour savoir qu'une version existe (Sparkle).
#
# A lancer apres make_dmg.sh, sur l'image notarisee. La signature EdDSA de
# l'image vient de la cle privee du trousseau (creee une fois par
# generate_keys) : sans elle, Sparkle refuse la mise a jour.
#
# Usage, depuis app/ : ./make_appcast.sh [notes.html]
# Le fichier de notes (HTML court) s'affiche dans la fenetre de mise a jour.
# Une fois ecrit : commiter appcast.xml sur main APRES avoir publie la
# release GitHub, sinon les apps installees iraient chercher une image qui
# n'existe pas encore.
set -euo pipefail

cd "$(dirname "$0")"

APP="Monitor Mac.app"
DEPOT="Jonathanlight/monitor_mac"
SIGN_UPDATE=.build/artifacts/sparkle/Sparkle/bin/sign_update

INFO="$APP/Contents/Info.plist"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$INFO")
BUILD=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$INFO")
SYSTEME=$(/usr/libexec/PlistBuddy -c 'Print LSMinimumSystemVersion' "$INFO")
DMG="Monitor-Mac-${VERSION}.dmg"

[ -f "$DMG" ] || { echo "Image absente : $DMG (lancer ./make_dmg.sh)" >&2; exit 1; }
[ -x "$SIGN_UPDATE" ] || { echo "sign_update absent : lancer swift package resolve" >&2; exit 1; }

# sparkle:edSignature="…" length="…"
SIGNATURE=$("$SIGN_UPDATE" "$DMG")

NOTES=""
if [ -n "${1:-}" ]; then
    # Les notes vont dans un bloc CDATA, que « ]]> » refermerait.
    if grep -q ']]>' "$1"; then
        echo "Notes refusées : « ]]> » couperait le bloc CDATA de $1" >&2; exit 1
    fi
    NOTES="      <description><![CDATA[$(cat "$1")]]></description>"
fi

cat > ../appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Monitor Mac</title>
    <link>https://github.com/${DEPOT}</link>
    <item>
      <title>${VERSION}</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>${BUILD}</sparkle:version>
      <sparkle:shortVersionString>${VERSION}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>${SYSTEME}</sparkle:minimumSystemVersion>
${NOTES}
      <enclosure url="https://github.com/${DEPOT}/releases/download/v${VERSION}/${DMG}"
                 type="application/octet-stream" ${SIGNATURE}/>
    </item>
  </channel>
</rss>
XML

echo "OK : $(cd .. && pwd)/appcast.xml (version ${VERSION}, build ${BUILD})"
