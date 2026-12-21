#!/usr/bin/env python3
"""Régénère db/seed_data/abacus_nomenclature.json depuis « Base Articles pour import ABACUS » (feuille « Simple »).

Usage : python3 script/build_abacus_json.py <classeur.xlsx> [sortie.json]
Colonnes : A n° compta, B Famille, C SousFamille, D Catégorie, E Libellé, F Unité. L'ordre du classeur est conservé.
"""
import json, sys
from openpyxl import load_workbook

src = sys.argv[1]
dst = sys.argv[2] if len(sys.argv) > 2 else "db/seed_data/abacus_nomenclature.json"
clean = lambda v: None if v is None or str(v).strip() == "" else " ".join(str(v).split())
out = []
for r in load_workbook(src, data_only=True)["Simple"].iter_rows(min_row=2, values_only=True):
    if not r[0] or not clean(r[4]):
        continue
    out.append({"nCompta": str(r[0]).strip(), "famille": clean(r[1]), "sousFamille": clean(r[2]),
                "categorie": clean(r[3]), "libelle": clean(r[4]), "unite": clean(r[5])})
with open(dst, "w", encoding="utf-8") as f:
    json.dump(out, f, ensure_ascii=False, indent=0)
    f.write("\n")
print(f"{len(out)} lignes -> {dst}")
