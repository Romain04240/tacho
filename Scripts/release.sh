#!/bin/zsh
# Construit Tacho en Release, signé Developer ID, et l'installe.
#
# Pourquoi un script plutôt qu'une commande retenue de mémoire : la signature
# automatique choisit « Apple Development », avec laquelle `SMAppService`
# refuse d'enregistrer le démon (-67056, « Codesigning failure loading plist »).
# Seul un certificat **Developer ID Application** convient à une app distribuée
# hors Mac App Store. L'oubli ne se voit qu'au moment d'installer le composant,
# longtemps après la compilation.
set -e

IDENTITY="Developer ID Application: Daniel-Romain BLANC (H3W3XYM2NZ)"
DERIVED="release"
APP="$DERIVED/Build/Products/Release/Tacho.app"

echo "▸ compilation Release, signature Developer ID"
xcodebuild -project Tacho.xcodeproj -scheme Tacho -configuration Release \
    -derivedDataPath "$DERIVED" \
    CODE_SIGN_STYLE=Manual \
    CODE_SIGN_IDENTITY="$IDENTITY" \
    PROVISIONING_PROFILE_SPECIFIER="" \
    DEVELOPMENT_TEAM=H3W3XYM2NZ \
    OTHER_CODE_SIGN_FLAGS="--timestamp" \
    build 2>&1 | tail -2

echo "▸ vérification"
# L'autorisation de débogage fait rejeter l'archive par le service de
# notarisation, et l'erreur n'arrive qu'après plusieurs minutes d'attente.
# La chercher ici coûte une seconde.
for binary in "$APP" "$APP/Contents/MacOS/tacho-helper"; do
    if codesign -d --entitlements - --xml "$binary" 2>/dev/null \
        | plutil -convert xml1 -o - - 2>/dev/null | grep -q "get-task-allow"; then
        echo "  ✘ $(basename "$binary") demande get-task-allow — la notarisation refusera."
        echo "    Supprimez le dossier $DERIVED et recompilez."
        exit 1
    fi
done
echo "  ✔ aucune autorisation de débogage"
for binary in "$APP" "$APP/Contents/MacOS/tacho-helper"; do
    authority=$(codesign -dv --verbose=2 "$binary" 2>&1 | grep '^Authority=' | head -1)
    case "$authority" in
        *"Developer ID Application"*) echo "  ✔ $(basename "$binary") — $authority" ;;
        *) echo "  ✘ $(basename "$binary") — $authority"; exit 1 ;;
    esac
done
test -f "$APP/Contents/Library/LaunchDaemons/fr.blanc-conseil.tacho.helper.plist" \
    || { echo "  ✘ plist du démon absent"; exit 1; }
echo "  ✔ plist du démon présent"

if [ "${1:-}" = "install" ]; then
    echo "▸ installation dans /Applications"
    pkill -x Tacho 2>/dev/null || true
    sleep 1
    ditto "$APP" /Applications/Tacho.app
    echo "  ✔ /Applications/Tacho.app"
fi
