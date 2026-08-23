#!/bin/zsh
# Fabrique l'image disque de distribution, signée Developer ID.
#
# Le DMG n'est pas seulement une archive : c'est ce que macOS présente à
# quelqu'un qui découvre l'application. D'où le raccourci vers /Applications —
# sans lui, une bonne moitié des gens lance l'app depuis l'image montée, et
# s'étonne ensuite qu'elle disparaisse.
#
# La notarisation n'est **pas** faite ici : elle exige un identifiant Apple, qui
# n'a rien à faire dans un script. Voir la marche à suivre affichée à la fin.
set -e
cd "$(dirname "$0")/.."

IDENTITY="Developer ID Application: Daniel-Romain BLANC (H3W3XYM2NZ)"
APP="release/Build/Products/Release/Tacho.app"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
STAGE="/tmp/tacho-dmg"
DMG="dist/Tacho-$VERSION.dmg"

test -d "$APP" || { echo "✘ pas de Release — lancez d'abord ./Scripts/release.sh"; exit 1; }

# Le billet de notarisation est agrafé à l'application **avant** l'empaquetage
# quand il existe déjà. Sans lui, une application copiée hors de l'image et
# lancée sur une machine hors ligne oblige Gatekeeper à interroger Apple, et
# refuse à défaut de réponse. D'où deux passages : une première image sert à
# obtenir le billet, la seconde le transporte.
echo "▸ agrafage de l'application, s'il y a un billet"
if xcrun stapler staple "$APP" >/dev/null 2>&1; then
    echo "  ✔ application agrafée"
else
    echo "  · pas encore de billet — notarisez cette image, puis relancez ce script"
fi

echo "▸ préparation de l'image ($VERSION)"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE" dist
ditto "$APP" "$STAGE/Tacho.app"
ln -s /Applications "$STAGE/Applications"

echo "▸ création"
hdiutil create -quiet -volname "Tacho" -srcfolder "$STAGE" \
    -ov -format UDZO -fs HFS+ "$DMG"

echo "▸ signature"
codesign --force --timestamp --sign "$IDENTITY" "$DMG"
codesign --verify --verbose=2 "$DMG" 2>&1 | tail -1

rm -rf "$STAGE"
echo "  ✔ $DMG ($(du -h "$DMG" | cut -f1))"
echo
echo "▸ il reste la notarisation, qui demande votre identifiant Apple :"
echo
echo "    xcrun notarytool store-credentials tacho \\"
echo "        --apple-id VOTRE_IDENTIFIANT --team-id H3W3XYM2NZ"
echo "    xcrun notarytool submit \"$DMG\" --keychain-profile tacho --wait"
echo "    xcrun stapler staple \"$DMG\""
echo
echo "  Le mot de passe demandé est un mot de passe d'application, à créer sur"
echo "  appleid.apple.com — jamais le mot de passe du compte."
