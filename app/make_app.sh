#!/bin/bash
#
# Assemble Monitor Mac.app a partir du binaire compile par SwiftPM.
#
# Aucune etape ne demande Xcode : le resultat est une application
# double-cliquable, signee ad-hoc, suffisante pour un usage personnel (spec 10).
set -euo pipefail

cd "$(dirname "$0")"

CONFIG=release
APP="Monitor Mac.app"

# Binaire universel : natif sur Intel comme sur Apple Silicon (sans Rosetta).
ARCHS=(--arch arm64 --arch x86_64)
swift build -c "$CONFIG" --product MonitorMac "${ARCHS[@]}"
BUILD_DIR=$(swift build -c "$CONFIG" --product MonitorMac "${ARCHS[@]}" --show-bin-path)

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BUILD_DIR/MonitorMac" "$APP/Contents/MacOS/MonitorMac"

# Sparkle (mises a jour) : le framework rejoint Contents/Frameworks, ou le
# binaire le cherche. ditto garde ses liens symboliques internes. Ses
# services XPC ne servent qu'aux apps sandboxees : retires (doc Sparkle).
mkdir -p "$APP/Contents/Frameworks"
ditto "$BUILD_DIR/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
rm -rf "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices" \
       "$APP/Contents/Frameworks/Sparkle.framework/XPCServices"
# La sortie d'otool est lue en entier d'abord : `grep -q` qui s'arrete au
# premier resultat ferait echouer otool (SIGPIPE), donc le test sous pipefail.
CHARGEMENT=$(otool -l "$APP/Contents/MacOS/MonitorMac")
if ! grep -q "@executable_path/../Frameworks" <<<"$CHARGEMENT"; then
    install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/MonitorMac"
fi

# La region de developpement et la liste des langues disent a AppKit que
# l'application existe en francais et en anglais : il fournit ses menus
# (Reglages…, Quitter Monitor Mac) dans celle des deux que retient macOS.
#
# L'identifiant de bundle n'est pas cosmetique : les notifications du jalon 3
# en dependent, et elles ne partent pas depuis un binaire nu.
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>              <string>Monitor Mac</string>
    <key>CFBundleDisplayName</key>       <string>Monitor Mac</string>
    <key>CFBundleDevelopmentRegion</key> <string>fr</string>
    <key>CFBundleLocalizations</key>     <array><string>fr</string><string>en</string></array>
    <key>CFBundleIdentifier</key>        <string>local.monitormac</string>
    <key>CFBundleVersion</key>           <string>4</string>
    <key>CFBundleShortVersionString</key><string>1.3</string>
    <key>CFBundleExecutable</key>        <string>MonitorMac</string>
    <key>CFBundleIconFile</key>          <string>AppIcon</string>
    <key>CFBundlePackageType</key>       <string>APPL</string>
    <key>LSMinimumSystemVersion</key>    <string>13.0</string>
    <key>LSApplicationCategoryType</key> <string>public.app-category.utilities</string>
    <key>LSUIElement</key>               <false/>
    <key>NSHighResolutionCapable</key>   <true/>
    <key>SUFeedURL</key>                 <string>https://raw.githubusercontent.com/Jonathanlight/monitor_mac/main/appcast.xml</string>
    <key>SUPublicEDKey</key>             <string>uMPgQGWEKC+zCd/hO0L6KfAlWOJaiPtLQKd/Cwnw+gw=</string>
    <key>SUEnableAutomaticChecks</key>   <true/>
    <key>NSAppleEventsUsageDescription</key><string>Monitor Mac demande au Finder de mettre à la Corbeille les fichiers système d'une application que vous désinstallez.</string>
</dict>
</plist>
PLIST

# Message d'autorisation d'acces au Finder dans chaque langue : macOS le
# prend dans le dossier .lproj de la langue retenue pour l'app.
mkdir -p "$APP/Contents/Resources/fr.lproj" "$APP/Contents/Resources/en.lproj"
cat > "$APP/Contents/Resources/fr.lproj/InfoPlist.strings" <<'STRINGS'
"NSAppleEventsUsageDescription" = "Monitor Mac demande au Finder de mettre à la Corbeille les fichiers système d'une application que vous désinstallez.";
STRINGS
cat > "$APP/Contents/Resources/en.lproj/InfoPlist.strings" <<'STRINGS'
"NSAppleEventsUsageDescription" = "Monitor Mac asks the Finder to move to the Trash the system files of an app you uninstall.";
STRINGS

# Icone : le logo est reduit a chaque taille que macOS attend (@1x et @2x),
# puis iconutil les assemble en .icns. Avant codesign, car les ressources
# sont scellees par la signature. Le dossier temporaire est toujours nettoye.
ICONSET="$(mktemp -d)/AppIcon.iconset"
trap 'rm -rf "$(dirname "$ICONSET")"' EXIT
mkdir "$ICONSET"
for TAILLE in 16 32 128 256 512; do
    sips -z "$TAILLE" "$TAILLE" Ressources/logo.png \
        --out "$ICONSET/icon_${TAILLE}x${TAILLE}.png" >/dev/null
    sips -z "$((TAILLE * 2))" "$((TAILLE * 2))" Ressources/logo.png \
        --out "$ICONSET/icon_${TAILLE}x${TAILLE}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

# Signature : Developer ID si le trousseau en a un (ou SIGN_IDENTITY), avec
# le hardened runtime et l'horodatage qu'exige la notarisation ; ad-hoc
# sinon, suffisant pour un usage personnel.
IDENTITE="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning \
    | awk -F'"' '/Developer ID Application/ && !v { v = $2 } END { print v }')}"
# Sparkle d'abord, de l'interieur vers l'exterieur, sans --deep (doc
# Sparkle) : ses outils, puis le framework, puis l'app qui les scelle.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
if [ -n "$IDENTITE" ]; then
    SIGNER=(codesign --force --options runtime --timestamp --sign "$IDENTITE")
else
    SIGNER=(codesign --force --sign -)
fi
"${SIGNER[@]}" "$SPARKLE/Versions/B/Autoupdate"
"${SIGNER[@]}" "$SPARKLE/Versions/B/Updater.app"
"${SIGNER[@]}" "$SPARKLE"
if [ -n "$IDENTITE" ]; then
    "${SIGNER[@]}" --entitlements Ressources/MonitorMac.entitlements "$APP"
    echo "Signée : $IDENTITE"
else
    "${SIGNER[@]}" "$APP"
    echo "Signature ad-hoc (aucun certificat Developer ID trouvé)"
fi

echo "OK : $(pwd)/$APP"
