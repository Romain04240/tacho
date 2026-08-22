#!/bin/zsh
# Publie la version : vérifie que le DMG est bien notarisé et agrafé, l'attache
# au brouillon de version, puis met la version en ligne.
#
# La vérification n'est pas une formalité : un DMG signé mais non notarisé
# s'installe sans rien dire **sur la machine qui l'a fabriqué**, et se fait
# bloquer par Gatekeeper partout ailleurs. C'est exactement le genre de défaut
# qu'on ne découvre qu'après l'avoir annoncé.
set -e
cd "$(dirname "$0")/.."

VERSION="${1:-1.0.0}"
DMG="dist/Tacho-$VERSION.dmg"
TAG="v$VERSION"

test -f "$DMG" || { echo "✘ $DMG introuvable"; exit 1; }

echo "▸ vérification du ticket de notarisation"
if ! xcrun stapler validate "$DMG" >/dev/null 2>&1; then
    echo "  ✘ le DMG n'est pas agrafé. Enchaînez :"
    echo "      xcrun notarytool submit \"$DMG\" --keychain-profile tacho --wait"
    echo "      xcrun stapler staple \"$DMG\""
    exit 1
fi
echo "  ✔ agrafé"

echo "▸ vérification Gatekeeper"
spctl --assess --type open --context context:primary-signature "$DMG" 2>&1 | tail -1

echo "▸ publication de $TAG"
gh release upload "$TAG" "$DMG" --clobber
gh release edit "$TAG" --draft=false
echo "  ✔ https://github.com/Romain04240/tacho/releases/tag/$TAG"
