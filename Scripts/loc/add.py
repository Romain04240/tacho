# -*- coding: utf-8 -*-
"""Ajoute des traductions au catalogue existant, sans rien y perdre.

Le catalogue complet a été fabriqué une fois (`build.py`) ; ensuite, chaque
chaîne nouvelle passe par ici. On repart du catalogue, jamais de zéro : une
reconstruction complète effacerait tout ce qui a déjà été traduit.

Usage : python3 Scripts/loc/add.py Scripts/loc/extra_<nom>.py
"""
import json, sys, re, collections, importlib.util, pathlib

spec = importlib.util.spec_from_file_location("extra", sys.argv[1])
extra = importlib.util.module_from_spec(spec)
spec.loader.exec_module(extra)

path = pathlib.Path("Resources/Localizable.xcstrings")
catalog = json.loads(path.read_text())

pat = re.compile(r"%(?:\d+\$)?(?:lld|@|\.\df|d)")
added = 0
for key, (en, es) in extra.T.items():
    a, b = collections.Counter(pat.findall(key)), collections.Counter(pat.findall(en))
    a["%%"], b["%%"] = key.count("%%"), en.count("%%")
    if a != b:
        raise SystemExit(f"espaces réservés différents\n  fr {key!r}\n  en {en!r}")
    c = collections.Counter(pat.findall(es)); c["%%"] = es.count("%%")
    if a != c:
        raise SystemExit(f"espaces réservés différents\n  fr {key!r}\n  es {es!r}")
    entry = catalog["strings"].setdefault(key, {})
    loc = entry.setdefault("localizations", {})
    # Le français est une localisation à part entière — l'identité — depuis que
    # le repli est l'anglais : sans son entrée, un Mac français lirait l'app en
    # anglais. Elle s'écrit ici, pour qu'aucune chaîne nouvelle ne l'oublie.
    for lang, text in (("fr", key), ("en", en), ("es", es)):
        loc[lang] = {"stringUnit": {"state": "translated", "value": text}}
    added += 1

path.write_text(json.dumps(catalog, ensure_ascii=False, indent=2, sort_keys=True))
print(f"{added} chaînes ajoutées · {len(catalog['strings'])} au total")
