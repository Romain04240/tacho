#!/bin/bash
# Contrôles de Tacho. À lancer avant de livrer, et en intégration continue.
#
#   ./Scripts/check.sh          tout
#   ./Scripts/check.sh lint     seulement l'analyse statique
set -uo pipefail
cd "$(dirname "$0")/.."

status=0
step() { printf '\n\033[1m%s\033[0m\n' "$1"; }
fail() { printf '  \033[31m✘\033[0m %s\n' "$1"; status=1; }
pass() { printf '  \033[32m✔\033[0m %s\n' "$1"; }

# ---------------------------------------------------------------- analyse
# Le plantage qui a coûté huit rapports venait d'un `shades[index]` dans une
# fermeture SwiftUI : deux tableaux calculés séparément, un index attribué dans
# une passe de rendu et utilisé dans une autre. Le motif est détectable.
step "Analyse statique — indexation dans les vues"
offenders=$(grep -rnE '\[[[:space:]]*(index|idx|i|offset|rank)[[:space:]]*[-+][^]]*\]|\b[a-zA-Z_]+\[[[:space:]]*(index|idx|offset)[[:space:]]*\]' \
    Sources/UI Sources/App Sources/Design 2>/dev/null \
    | grep -v '\[safe:' \
    | grep -v '^\s*//' \
    | grep -vE '^\S+:[0-9]+:\s*///') || true
if [ -n "$offenders" ]; then
    fail "indexation par variable dans du code de vue — préférer un élément qui porte sa donnée, ou [safe:]"
    echo "$offenders" | sed 's/^/      /'
else
    pass "aucune indexation par variable dans Sources/UI, Sources/App, Sources/Design"
fi

step "Analyse statique — accès forcés"
forced=$(grep -rnE '(\btry!|\bas!|\!\.\s*$)' Sources --include='*.swift' 2>/dev/null \
    | grep -v 'Tests/') || true
if [ -n "$forced" ]; then
    fail "déballage ou conversion forcés — ils plantent en production"
    echo "$forced" | sed 's/^/      /'
else
    pass "aucun try! ni as! dans Sources"
fi

step "Analyse statique — unités de temps CPU"
# `ri_user_time` est en unités de mach absolute time, jamais en nanosecondes.
# Toute lecture de ces champs doit passer par CPUTimebase.
raw=$(grep -rn 'ri_user_time\|ri_system_time' Sources --include='*.swift' 2>/dev/null \
    | grep -v 'CPUTimebase' \
    | grep -v '///' \
    | grep -v '^\S*:[0-9]*: *//') || true
suspicious=$(echo "$raw" | grep -v 'ProcessSampler.swift' | grep -v 'CPUTimebase.swift') || true
if [ -n "$suspicious" ]; then
    fail "temps CPU lu hors des deux seuls fichiers autorisés à le convertir"
    echo "$suspicious" | sed 's/^/      /'
else
    pass "les temps CPU ne sont lus que là où ils sont convertis"
fi

[ "${1:-all}" = "lint" ] && exit $status

# ------------------------------------------------------------------ build
step "Compilation"
if xcodebuild -project Tacho.xcodeproj -scheme Tacho -configuration Debug \
        -destination 'platform=macOS' -derivedDataPath build build \
        CODE_SIGNING_ALLOWED=NO 2>&1 | grep -qa 'BUILD SUCCEEDED'; then
    pass "BUILD SUCCEEDED"
else
    fail "la compilation échoue"
fi

step "Avertissements"
warnings=$(xcodebuild -project Tacho.xcodeproj -scheme Tacho -configuration Debug \
    -destination 'platform=macOS' -derivedDataPath build build \
    CODE_SIGNING_ALLOWED=NO 2>&1 | grep -a 'warning:' | grep -v appintents | sort -u) || true
if [ -n "$warnings" ]; then
    fail "$(echo "$warnings" | wc -l | tr -d ' ') avertissement(s)"
    echo "$warnings" | sed 's/^/      /'
else
    pass "aucun avertissement"
fi

# ------------------------------------------------------------------ tests
step "Tests"
output=$(xcodebuild -project Tacho.xcodeproj -scheme Tacho -configuration Debug \
    -destination 'platform=macOS' -derivedDataPath build test \
    CODE_SIGNING_ALLOWED=NO 2>&1) || true
echo "$output" | grep -aE '^􀢄' | sed 's/^/      /'
summary=$(echo "$output" | grep -aE 'Test run with' | tail -1)
if echo "$summary" | grep -qa 'passed'; then
    pass "${summary#*􁁛 }"
else
    fail "${summary:-tests non exécutés}"
fi

printf '\n'
[ $status -eq 0 ] && printf '\033[32mTous les contrôles passent.\033[0m\n' \
                  || printf '\033[31mDes contrôles échouent.\033[0m\n'
exit $status
