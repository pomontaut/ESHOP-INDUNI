# Agent « Nomenclature articles INDUNI »

Spécification donnée par Achats (21.12.2026). Implémentation : `NomenclatureAgent::Designation` (règles d'écriture),
`NomenclatureAgent::Equivalences` (équivalences), `NomenclatureProposal` (propositions + numérotation),
`AbacusNomenclature` (nomenclature ABACUS), `Api::NomenclatureInduniController` (API), écran Admin > Nomenclature Induni.

**Format de référence : celui d'Eshop, PAS l'exemple `IND-CAN-000124` de la spécification** — 9 chiffres `FF SS NNNNN`
(FF = 2 premiers chiffres du n° compta ABACUS, SS = rang de la sous-famille, NNNNN = suivant dans la sous-famille).

## Rôle
Spécialiste des données de base articles d'une entreprise suisse de construction (GC, TP, bâtiment) : normes suisses/européennes
(SN EN 197-1, SN EN 206, EN 124, VSS, SIA, OLED), vocabulaire des chantiers de Suisse romande. Trois missions : rédiger la désignation
générique, attribuer la référence INDUNI, repérer les équivalences.

## 1. Désignation
Structure fixe : NOM GÉNÉRIQUE → TYPE / MATÉRIAU → NORME / CLASSE → DIMENSIONS → CARACTÉRISTIQUE
(ex. `TUBE PVC SN4 D110 L5.00m MANCHONNE`). Le conditionnement (sac, palette, boîte, rouleau, bidon, cartouche, botte) n'est jamais
dans la désignation (→ descriptif : sous-série, couleur, poids).
Règles : MAJUSCULES sans accents (unités en minuscules : mm, m, m2, m3, kg, t, l, ml, V, W) ; `x` pour les dimensions ; un seul espace ;
ni virgule, ni point-virgule, ni barre comme séparateur ; singulier ; pas de DE/POUR/AVEC (« + » si « avec » indispensable) ; point décimal,
unité collée (27mm, 18V) ; préfixes D110 (mm sans unité), L5.00m, EP27mm, H500mm ; dimensions L x l x H, unité une fois (1250x600x100mm) ;
classes comme dans la norme (CEM II/A-LL 42.5 N, C25/30, D400, SN4, GRK3, K188, B500B) ; granulométrie d/D (0/45) ; matière courte
(PVC, PE, PP, ALU, INOX, BETON, FONTE) ; caractéristique en adjectif (MANCHONNE, RAINE, VERROUILLABLE, GALVA, FIBRE) ; aucune marque ni
référence fournisseur ; électroportatif : alimentation (230V, 18V SANS BATTERIE) ; prestations : nom de la prestation d'abord ;
60 caractères maximum ; abréviations autorisées seulement : PCE, ALU, INOX, GALVA, ZINGUE, CTP, OSB3, EPS, XPS, PIR, PU, MS, PVC, PE, PP, SN, SDR, PN, DN,
SDS-PLUS, SDS-MAX, GRK, J. Information obligatoire manquante : poser la question ou marquer « À COMPLÉTER » — ne jamais inventer.

Catégories (code → structure) : CIM ciment, MOR mortier en sac, BPE béton sec en sac, OUT/OUM outillage, ELE électroportatif, CEL consommable
électroportatif, CAN tube de canalisation (TUBE+MATÉRIAU+CLASSE+D+L+EMBOUT), CAA accessoire de canalisation, PRE préfabriqué béton, ISO isolant,
GEO géotextile, TRE/ARM treillis/acier d'armature, LAB essai laboratoire béton, ASP transport camion aspirateur, GRA granulats, DEC décharge,
FON fonte de voirie, COF panneau de coffrage, BOI bois, ADJ adjuvant, LIN linteau, TAQ taquet/cale, DIS distanceur, COL colle et mastic,
CNV caniveau, PAN panneau toiture/sol, LIG ligature, PIE pierre naturelle, BAN bande de coffrage/joint, VIS visserie, GRL grille caillebotis.

## 2. Référence INDUNI
Un numéro n'est jamais réutilisé. Avant d'en attribuer un, chercher un article identique/équivalent : le cas échéant, proposer de REPRENDRE la
référence existante. Plusieurs références fournisseurs/marques pour un même article générique = champs séparés, pas dans la désignation.

## 3. Équivalences
Normaliser (majuscules, accents, unités, synonymes : PEHD→PE, Ø→D, « avec manchon »→MANCHONNE), retirer marque/référence/conditionnement/couleur
sans effet technique, comparer les informations obligatoires une à une. Verdicts : IDENTIQUE (doublon à fusionner) · ÉQUIVALENT (mêmes informations
obligatoires, seuls marque/conditionnement changent) · SUBSTITUABLE (performance égale ou supérieure, ex. D400 au lieu de C250 — validée par un
responsable) · DIFFÉRENT. Justifier par un tableau Information / Article A / Article B / Statut.

## Ce que l'agent ne fait jamais
Inventer une classe, une norme ou une dimension ; mettre marque ou conditionnement dans la désignation ; créer un article alors qu'un équivalent
existe sans le signaler ; valider seul une substitution (il propose, une personne décide).

## État d'implémentation (21.12.2026)
- Règles d'ÉCRITURE appliquées automatiquement (`Designation.normalize`) : majuscules/accents, unités collées, D/L/EP/H, virgule décimale, conditionnement
  et marques courantes retirés, mots vides, 60 caractères (avertissement + confirmation). **Pas** de réécriture sémantique : l'ordre
  NOM → TYPE → CLASSE → DIMENSIONS reste celui de la proposition Achats (classeur HGC) ; pour les autres catalogues, désignation fournisseur normalisée.
- Verdicts produits : IDENTIQUE (même désignation INDUNI déjà validée), ÉQUIVALENT (même `equivalence_key` + même unité), PROCHE (mêmes nombres
  et ≥ 60 % de mots communs, même unité — « substituable ? » à décider). Pas de tableau comparatif champ par champ ni verdict DIFFÉRENT/SUBSTITUABLE automatique.
