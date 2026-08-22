# -*- coding: utf-8 -*-
"""Fabrique les catalogues de chaînes à partir de l'extraction Xcode.

L'ordre des traductions est vérifié contre le préfixe de chaque source :
un décalage d'une ligne traduirait tout le reste de travers, en silence.
"""
import json, sys, collections
sys.path.insert(0, "Scripts/loc")
import t1, t2, t3

S = "/private/tmp/claude-501/-Users-romain04240-Developpement-Tacho/8ac7ba57-4a27-4e32-af8d-6e51bf8415af/scratchpad"
extracted = json.load(open(f"{S}/strings.json"))
units = extracted["Resources/Localizable.xcstrings"]
rows = t1.T + t2.T + t3.T
assert len(rows) == len(units), f"{len(rows)} traductions pour {len(units)} chaînes"

def check_placeholders(src, dst, lang, index):
    import re
    pat = re.compile(r"%(?:\d+\$)?(?:lld|@|\.\df|d)")
    a, b = collections.Counter(pat.findall(src)), collections.Counter(pat.findall(dst))
    # Un « %% » perdu ou ajouté casse le formatage aussi sûrement qu'un
    # espace réservé manquant : on le compte aussi.
    a["%%"], b["%%"] = src.count("%%"), dst.count("%%")
    if a != b:
        raise SystemExit(f"[{index}] {lang} : espaces réservés différents\n  fr {src!r}\n  {lang} {dst!r}")

catalog = {"sourceLanguage": "fr", "version": "1.0", "strings": {}}
for (index, prefix, en, es), unit in zip(rows, units):
    key = unit["id"]
    src = unit["source"]
    if not src.startswith(prefix):
        raise SystemExit(f"[{index}] désalignement : attendu {prefix!r}, trouvé {src[:40]!r}")
    if not src:
        continue
    for lang, text in (("en", en), ("es", es)):
        check_placeholders(src, text, lang, index)
    entry = {"localizations": {}}
    if unit["note"] and not unit["note"].startswith("No comment"):
        entry["comment"] = unit["note"]
    for lang, text in (("en", en), ("es", es)):
        entry["localizations"][lang] = {
            "stringUnit": {"state": "translated", "value": text}}
    catalog["strings"][key] = entry

json.dump(catalog, open("Resources/Localizable.xcstrings", "w"),
          ensure_ascii=False, indent=2, sort_keys=True)
print(f"Localizable.xcstrings : {len(catalog['strings'])} chaînes × 2 langues")

# L'Info.plist de l'app : seul le copyright se traduit.
info = {"sourceLanguage": "fr", "version": "1.0", "strings": {
    "CFBundleDisplayName": {"localizations": {
        l: {"stringUnit": {"state": "translated", "value": "Tacho"}} for l in ("en", "es")}},
    "CFBundleName": {"localizations": {
        l: {"stringUnit": {"state": "translated", "value": "Tacho"}} for l in ("en", "es")}},
    "NSHumanReadableCopyright": {"localizations": {
        "en": {"stringUnit": {"state": "translated",
                              "value": "© 2026 Blanc Conseil. Free software."}},
        "es": {"stringUnit": {"state": "translated",
                              "value": "© 2026 Blanc Conseil. Software libre."}}}},
}}
json.dump(info, open("Resources/InfoPlist.xcstrings", "w"),
          ensure_ascii=False, indent=2, sort_keys=True)
print("InfoPlist.xcstrings : 3 chaînes")
