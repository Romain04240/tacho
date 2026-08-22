#!/bin/zsh
# Met le catalogue à jour depuis le code, et dit ce qui reste à traduire.
#
# `xcodebuild -exportLocalizations` refuse de tourner ici : la langue de
# développement est l'anglais — pour que les langues non prises en charge y
# retombent — alors que les clés du catalogue sont des phrases françaises.
# L'outil de plus bas niveau, lui, ne s'en soucie pas : il lit les
# `.stringsdata` produits par le compilateur, qui sont la vérité sur ce que le
# code demande réellement à traduire.
set -e
cd "$(dirname "$0")/.."

echo "▸ compilation (pour produire les .stringsdata)"
xcodebuild -project Tacho.xcodeproj -scheme Tacho -configuration Debug \
    -derivedDataPath build -destination 'platform=macOS' \
    CODE_SIGNING_ALLOWED=NO build 2>&1 | grep -qa 'BUILD SUCCEEDED' \
    || { echo "  ✘ la compilation échoue"; exit 1; }

data=(build/Build/Intermediates.noindex/Tacho.build/Debug/Tacho.build/Objects-normal/*/*.stringsdata)
echo "▸ synchronisation de ${#data} fichiers de chaînes"
# `--skip-marking-strings-stale` : une chaîne absente d'une compilation
# partielle ne doit pas être marquée périmée, encore moins supprimée.
xcrun xcstringstool sync Resources/Localizable.xcstrings \
    --stringsdata $data --skip-marking-strings-stale

echo "▸ chaînes sans traduction"
python3 - <<'PY'
import json
catalog = json.load(open("Resources/Localizable.xcstrings"))
missing = []
for key, entry in sorted(catalog["strings"].items()):
    localizations = entry.get("localizations", {})
    for language in ("fr", "en", "es"):
        unit = localizations.get(language, {}).get("stringUnit", {})
        if unit.get("state") != "translated":
            missing.append((key, language))
            break
if not missing:
    print("  ✔ aucune")
else:
    print(f"  {len(missing)} à traduire :")
    for key, language in missing:
        print(f"    [{language}] {key!r}")
PY
