#!/usr/bin/env python3
"""Ajoute « segmentation4 » (Libellé ABACUS) aux lignes de nomenclature_induni.json.

Règle : (n° compta, sous-famille, catégorie) retrouvé dans abacus_nomenclature.json ; libellé unique -> repris ;
sinon le libellé dont tous les nombres et ≥ 75 % des mots (singulier/pluriel ignoré) figurent dans la désignation INDUNI / fournisseur, s'il est sans ex æquo ;
sinon vide (à compléter par Achats). Ne touche pas aux lignes déjà renseignées.
"""
import json, re, unicodedata
norm = lambda s: re.sub(r"[^a-z0-9.]+", " ", "".join(c for c in unicodedata.normalize("NFD", (s or "").lower()) if unicodedata.category(c) != "Mn")).strip()
abacus = json.load(open("db/seed_data/abacus_nomenclature.json"))
by = {}
for a in abacus:
    by.setdefault((a["nCompta"], norm(a["sousFamille"]), norm(a["categorie"])), []).append(a["libelle"])
path = "db/seed_data/nomenclature_induni.json"
items = json.load(open(path))
n = 0
for it in items:
    if it.get("segmentation4"): continue
    libs = by.get((it["nCompta"], norm(it["segmentation2"]), norm(it["segmentation3"])))
    pick = None
    if libs and len(libs) == 1: pick = libs[0]
    elif libs:
        stem = lambda t: t[:-1] if len(t) > 3 and t[-1] in "sx" else t
        text = {stem(t) for t in norm((it["induniDesignation"] or "") + " " + (it["supplierDesignation"] or "")).split()}
        scored = []
        for l in libs:
            toks = {stem(t) for t in norm(l).split()}
            nums = {t for t in toks if re.search(r"\d", t)}
            frac = len(toks & text) / len(toks)
            if nums <= text and frac >= 0.75: scored.append((frac, len(toks), l))
        scored.sort(reverse=True)
        pick = scored[0][2] if scored and (len(scored) == 1 or scored[0][:2] != scored[1][:2]) else None
    it["segmentation4"] = pick
    n += bool(pick)
json.dump(items, open(path, "w"), ensure_ascii=False, indent=1); open(path, "a").write("\n")
print(n, "/", len(items), "libellés renseignés")
