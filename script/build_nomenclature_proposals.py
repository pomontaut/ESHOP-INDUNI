#!/usr/bin/env python3
"""Propositions de nomenclature d'un catalogue (classeur Achats) -> JSON de propositions.

Usage : python3 script/build_nomenclature_proposals.py <classeur.xlsx> <feuille> <fournisseur> <sortie.json>
Ex.   : python3 script/build_nomenclature_proposals.py HGC_articles_designation_induni_V0.xlsx HGC "HG COMMERCIALE" db/seed_data/nomenclature_proposals_hgc.json
Colonnes (ligne 2 = en-têtes) : B n° article, C désignation fournisseur, D nouvelle désignation, E-H niveaux 1-4,
I n° compta ABACUS, J correspondance (Exacte / Proche / Hors base), N unité de prix.
"""
import json, sys
from openpyxl import load_workbook

src, sheet, supplier, dst = sys.argv[1:5]
clean = lambda v: None if v is None or str(v).strip() == "" else " ".join(str(v).split())
out = []
for r in load_workbook(src, data_only=True)[sheet].iter_rows(min_row=3, values_only=True):
    if not r[1]:
        continue
    m = (clean(r[9]) or "").lower()
    out.append({"supplierName": supplier, "supplierReference": str(r[1]).strip(), "supplierDesignation": clean(r[2]),
                "proposedDesignation": clean(r[3]), "segmentation1": clean(r[4]), "segmentation2": clean(r[5]),
                "segmentation3": clean(r[6]), "segmentation4": clean(r[7]),
                "nCompta": str(int(r[8])) if r[8] not in (None, "") else None,
                "match": "exacte" if m.startswith("exacte") else "proche" if m.startswith("proche") else "hors_base",
                "priceUnit": clean(r[13])})
with open(dst, "w", encoding="utf-8") as f:
    json.dump(out, f, ensure_ascii=False, indent=0)
    f.write("\n")
print(f"{len(out)} lignes -> {dst}")
