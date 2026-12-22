# ESHOP-INDUNI

Rails procurement app for Induni & Cie SA (Swiss construction company).
Employees order construction materials from a set of supplier catalogs
through a single-page app; buyers/admins manage suppliers, chantiers
(worksites), users and pricing.

Primary contact / owner: pomontaut@induni.ch (Pierre-Olivier Montaut),
communicates in French, terse and direct, reports real production bugs from
screenshots of actual sent orders.

## Architecture

- **Rails 8** backend (`app/controllers/api/*` for the SPA's JSON API,
  `app/controllers/admin/*` for server-rendered admin CRUD screens).
- **`public/catalogue.html`** is the entire customer-facing SPA: one huge
  HTML file with inline `<style>` and multiple inline `<script>` blocks, no
  build step, no framework. It is served as a static file and talks to the
  Rails JSON API. When editing it, always JS-syntax-check before committing:
  ```
  node -e "const fs=require('fs');const html=fs.readFileSync('public/catalogue.html','utf8');[...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].forEach((m,i)=>{try{new Function(m[1])}catch(e){console.log(i,e.message)}})"
  ```
- Key models: `Supplier`, `Product`, `Order`/`OrderLine`, `User`, `Chantier`,
  `DieselPrice`, `CanplastSurcharge`.
- Order PDF is rendered **server-side** from `app/views/orders/bon_de_commande.html.erb`
  via `ApplicationController#render_order_pdf` (WickedPdf) — this is what's
  actually emailed to suppliers. `public/catalogue.html`'s client-side
  `buildOrderHtml()` is a *separate* implementation used only for the
  "Prévisualisation"/download-PDF fallback; keep both in sync when either
  changes, since the emailed PDF does NOT reuse the client HTML.

## Suppliers (13 as of this writing)

HGC, Canplast, Leuba HIAG, CreaBeton, MBT, ALZO AG, Soreval, BTest, LCBE,
Sika (confidential pricing), GANAMAT SA. Seeded from
`db/seed_data/catalog_products.json` + `lib/tasks/catalog_seed.rake`'s
`required_suppliers` hash.

**When adding a new supplier/catalog, always add it to `User::SUPPLIERS`**
(`app/models/user.rb`) — this list drives the admin "catalogues fournisseurs"
checkboxes. Forgetting it means admins can never explicitly grant/restrict
that catalog, and — combined with the blank-array bug below — can make the
catalog silently invisible to users with any manual restriction.

## Critical rules learned the hard way

- **Confidential pricing (`Supplier#confidential_pricing`, e.g. Sika)**: the
  real net price must NEVER reach the browser or a supplier PDF outside the
  Analyse achat module. This has leaked multiple times through different
  paths — check all of these whenever confidential pricing changes:
  `Api::ProductsController#index` (masks to 0), stale in-browser cart state
  (`refreshCartFromCatalog()` in catalogue.html re-fetches before generating
  any order), `catalog_seed.rake`'s idempotent seed (a Sika supplier
  auto-created via `find_or_create_by!` elsewhere could get
  `confidential_pricing: false` and never get corrected — see the explicit
  `Supplier.where(name: "Sika", confidential_pricing: false).update_all(...)`
  correction), and the order PDF template itself
  (`orders/bon_de_commande.html.erb` — must show "Conformément à nos accords
  cadre" instead of any price/montant for confidential suppliers).
- **`catalog_seed.rake`'s `required_suppliers.each { |name,attrs| ...
  update!(attrs) if supplier.new_record? }`** only applies attrs to brand-new
  rows — it will NEVER retroactively fix an existing supplier. Any
  correction to already-seeded data needs an explicit one-time
  `Supplier.where(...).update_all(...)` line after the loop (see the Sika
  and CreaBeton/Soreval examples in that file).
- **`allowed_suppliers` hidden-blank-fallback**: the admin user form submits
  a trailing empty `allowed_suppliers[]` even when every checkbox is
  unchecked. Always `.reject(&:blank?)` this param server-side
  (`Admin::UsersController#user_params`) — otherwise `["", ...]` is treated
  as an explicit (and empty-intersecting) restriction, hiding every catalog
  from that user. `User#effective_visible_suppliers` also treats a
  blank-only array as "no restriction" defensively.
- **Order contact data**: `Order` has `contact`, `phone`,
  `delivery_address`, `conducteur_travaux` columns, persisted by
  `Api::OrdersController#create` from the order form. Never hardcode a
  name/address in the PDF template again — it happened once already
  (`bon_de_commande.html.erb` used to show "Pierre-Olivier MONTAUT" and the
  Induni depot address unconditionally).
- **Chantier visibility** (`Chantier.visible_to`) has 3 tiers: admin → all;
  `User#chantier_access_scope == "secteur"` → all chantiers sharing
  `Chantier#secteur` with the user's `User#sector`; default → only
  chantiers where the user's email matches `email_technicien` /
  `email_contremaitre` / `email_chef_equipe`.
- **HTTP caching**: `/api/*` responses always set `Cache-Control: no-store`
  (`ApplicationController#prevent_api_caching`) — some browsers (observed:
  Edge, not Firefox) heuristically cache JSON GETs with no explicit header,
  serving stale/empty catalogs indefinitely.
- **`equivalence_key` (HGC ↔ Canplast, etc.)**: every time new HGC reference
  data is added or updated (new tariff, new products), re-check whether it
  should be linked to/unlinked from its Canplast (or other supplier)
  equivalent. Only an EXACT diameter match is a valid equivalence — never a
  nominal/rounded DN-to-OD approximation (e.g. DN100 ≠ Ø110mm). This was
  explicitly corrected once already after 16 mismatched links were seeded by
  mistake (see the `unlink_coude_equivalences_with_mismatched_diameter`
  migration) — always verify the real diameter on both sides before setting a
  shared `equivalence_key`, not just the product family/designation.
- **Delivery/transport fees (RPLP, zones, forfaits, HILTI, Matériel Induni...)
  are computed ONLY client-side, in `catalogue.html`** — there is no
  server-side re-derivation of this pricing logic, by design (one source of
  truth instead of duplicating per-supplier tariffs in Ruby). The pipeline is:
  `transportDetailsInduni(sub,supplier,weightOverride,chantierNom)` (raw
  numbers) → `transportHtmlInduni(...)` (cart/preview display) and
  `transportLineItemsInduni(...)` (the same fees as a plain `[{label,
  amount}]` array) → `sendOrderByEmail` sends that array as `extra_charges` in
  the `/api/orders` POST body → `Api::OrdersController#create` persists it
  verbatim to `Order#extra_charges` (JSON column, no recomputation) →
  `Order#grand_total` and the "totals" box in `orders/bon_de_commande.html.erb`
  (the real emailed PDF) render it. **Adding a new supplier fee (or changing
  an existing one) means updating all three of `transportDetailsInduni`,
  `transportHtmlInduni` AND `transportLineItemsInduni`** — the ERB template
  and `Order` model never need touching since they're generic over
  `extra_charges`, but forgetting `transportLineItemsInduni` specifically
  (easy to do, since the cart/preview UI already looks correct via
  `transportHtmlInduni` and nothing locally signals the gap) silently drops
  the fee from the real PDF sent to the supplier — exactly how the Canplast
  delivery-fee bug happened (fee computed and shown everywhere in the
  browser, but never sent to the backend at all, for every supplier with
  transport logic, not just Canplast). Confidential-pricing suppliers must
  keep masking `extra_charges` the same way as the merchandise total.

## Fournisseur : plusieurs adresses e-mail de commande

**Tous** les champs e-mail d'un fournisseur (`Supplier::EMAIL_COLUMNS` : défaut, 2e adresse, canton)
accettent une ou plusieurs adresses séparées par `,` `;` ou espace, normalisées en
« a@x.ch, b@x.ch » (`before_validation`, champs `text_field` — pas `email_field`, le
navigateur refuse `;`). Les adresses invalides sont nommées dans l'erreur.

`Supplier#email_secondaire` (Admin > Fournisseurs, optionnelle) s'ajoute à l'adresse
principale **ou** à celle du canton du chantier : `Supplier#order_emails(canton)`
= destinataires séparés par une virgule, utilisé par `OrderMailer` (envoi,
relance), `Api::OrdersController` et — côté SPA — `supplierOrderEmailInduni()`
(`supplierDefaultEmails` + `supplierExtraEmails` de `/api/me`) pour pré-remplir le
champ « À » (modifiable) et pour la sélection multi-fournisseurs. Le bon de
commande PDF affiche les deux adresses.

## Canton d'un chantier : Nyon = GENEVE

`Chantier#canton` (Admin > Chantiers) pilote l'e-mail de commande par canton, les frais Matériel Induni et le contrôle `supplierCantonGuardInduni`.
**Règle métier : les chantiers de Nyon (ville « Nyon » ou NPA 1260) relèvent du canton de GENEVE, jamais de Vaud** : forcé à chaque enregistrement
(`Chantier#force_geneve_for_nyon`, `Chantier.nyon?`), migration `SetNyonChantiersToGeneve` pour l'existant. Un chantier créé hors modèle
(`insert_all`, seed) n'applique pas le callback : repasser la migration ou enregistrer la fiche.

## Plusieurs personnes par rôle sur un chantier (gros chantiers)

La personne « principale » (technicien, contremaître, chef d'équipe, contact
réception livraison) reste dans les colonnes de `chantiers` ; les autres sont des
`ChantierContact` (role/nom/natel/email), saisies par « ＋ Ajouter … » dans Admin >
Chantiers (`accepts_nested_attributes_for :contacts`, ✕ ou champs vidés =
suppression). Effets : l'e-mail d'un technicien/contremaître/chef d'équipe
supplémentaire donne accès au chantier (`Chantier.visible_to`) et est repris par
`Chantier.matching_person` (affectations) ; `/api/me` expose `techniciens`,
`emailsTechnicien` (tous en copie de commande) et `contactsLivraison` (liste
proposée dans le champ « contact » du bon de commande, téléphone auto) via
`Chantier#team_json`. Le champ « contact » du bon de commande propose (liste + pastilles cliquables, saisie libre toujours possible) le contact réception, tous les contremaîtres et chefs d'équipe du chantier (`Chantier#delivery_contacts`), téléphone auto. Le contact de réception supplémentaire ne donne PAS accès au
chantier. Le conducteur de travaux reste unique (approbateur N+1).

## Visibilité des commandes par chantier / remise à zéro

**Un utilisateur non-admin ne voit que les commandes des chantiers qui lui sont
visibles** (`Order.visible_to(user)` = `Chantier.visible_to` : e-mail sur la fiche
chantier, secteur, ou affectation explicite Admin > Utilisateurs > « Chantiers »),
quel que soit l'auteur de la commande — et plus ses propres commandes sur d'autres
chantiers. Appliqué partout : Dashboard (`Api::OrdersController#index`) ET pages
serveur `/orders` + `/orders/:id/order_lines` (qui étaient ouvertes à tout
utilisateur connecté). Le chantier d'une commande n'a pas de clé étrangère : il est
lu dans `notes` (« Chantier: <nom> | … »), voir `Order.chantier_name_of`.
`Api::OrdersController#create` n'impose pas (encore) que le chantier saisi soit
l'un des siens. Reste ouvert à tout utilisateur connecté : `/products`, `/suppliers`
(CRUD historique, prix y compris confidentiels) — à restreindre.
Admin > Commandes (`Admin::OrdersController`, propriétaire seulement =
`User::PERMANENT_ADMIN_EMAILS`) : export CSV puis « VIDER LES COMMANDES » (phrase à
taper). `OrderNumberFloor` garde la numérotation ESHOP_INDUNI_nn après purge (case
« repartir à 01 » en option).
Champ « Conserver ces commandes » (numéros exacts, ex. une vraie commande) : tout est
supprimé SAUF ceux-là ; un numéro inconnu annule l'opération ; la numérotation continue
alors toujours. Barre de recherche du Dashboard (`GET /api/orders?q=`, `Order.matching_query`) : tous les mots
saisis (sans accents/casse, début ou milieu de mot) parmi n° de commande, fournisseur,
chantier, auteur et référence + nom de chaque article ; porte sur les 3'000 commandes
visibles les plus récentes (résultat ≤ 500), toujours limitée à `Order.visible_to` ; les
articles trouvés s'affichent sous le n° (`dashMatchedItemsHtml`).
Export CSV du Dashboard (`exportOrdersCsv(withLines)`) : « Exporter CSV » = 1 ligne par commande ; « Exporter CSV avec lignes de commande » = 1 ligne par article (réf., désignation, quantité, prix unitaire et total ligne dans la devise de la commande ; montant de la commande sur la 1re ligne seulement ; prix confidentiels « Confidentiel »), sur les commandes filtrées affichées.
Bouton « 🗑 Supprimer » par ligne du Dashboard (`DELETE /api/orders/:id`) :
admin uniquement (bouton masqué ET 403 côté serveur), supprime commande + lignes sans
envoyer d'e-mail (le fournisseur n'est pas prévenu — « Annuler » sert à ça), le numéro
n'est jamais réattribué. « Envoyer à… » (Dashboard, `POST /api/orders/:id/forward`) : copie d'une
commande déjà envoyée à une autre adresse + Cci optionnel à l'utilisateur, sans toucher
à l'historique d'envoi ; redirigé vers l'adresse de test en environnement test.

## Bon de commande PDF : nom de fichier et trombone 📎 du Dashboard

Nom du PDF = `Order#pdf_filename` : `commande_<n° commande>_<chantier>_<fournisseur>.pdf` (sans accents, caractères interdits → `_`, chaque partie ≤ 40 car.), utilisé comme pièce jointe
par `OrderMailer#send_order` (envoi, relance, « Envoyer à… », renvoi) ; côté navigateur `orderPdfNameInduni(no,chantier,fournisseur)` applique la même règle au PDF de repli « Ouvrir dans Outlook »
(`preview_pdf`). Bouton 📎 par ligne du Dashboard (`openOrderPdf(id)`) → `GET /api/orders/:id/pdf` (`Api::OrdersController#pdf`) : le PDF n'est PAS stocké, il est regénéré à la demande
par `render_order_pdf` (même gabarit que l'envoi ; prix masqués pour les fournisseurs à prix confidentiel) dans le périmètre `Order.visible_to` (404 hors périmètre).

## Photos des articles HGC (récupérées sur www.hgc.ch)

460 des 614 articles HGC ont une photo (`image` = `/images/products/hgc-<id média>.jpg`, 479 px,
213 fichiers : les variantes d'un même produit partagent la photo). Source : l'API
publique de recherche de HGC, `GET https://www.hgc.ch/api/search/autocomplete?term=<n° article>`
(renvoie `image.medias` en 240/479/958 px) ; script réutilisable `script/fetch_hgc_images.py`
(args : catalogue JSON, fichier de résultats, dossier de destination, limite) qui n'écrit
que les articles SANS image, 0,3 s entre requêtes. 114 articles absents du site public
HGC restent sans photo (icône grue). Un nouvel article HGC : relancer le script puis
renseigner `image` dans `catalog_products.json`. Les photos appartiennent à HGC (usage
interne d'un client).

## Fiche article + photos : Swisspor, Sika, ALZO

`Product#fiche_url` (colonne, seed `ficheUrl` de `catalog_products.json`, exposée par `/api/products`
en `ficheUrl`) → lien « 🔗 Fiche article » (`supplierSheetLinkHtml`, même emplacement que le lien HGC).
Aucun stock pour ces fournisseurs. Récupération sur les sites fournisseurs (usage interne, photos
copiées dans `public/images/products/`) : **Swisspor** `script/fetch_swisspor_media.py` (recherche du site par
2 premiers mots du nom, page = titre dont tous les mots figurent dans l'article ; 836/1248 pages exactes
+ 820 photos 300x200, le reste = lien de recherche swisspor.com sans photo) ; **Sika**
`script/fetch_sika_media.py` (plan du site `products.sitemap.xml`, photo seulement si le nom de fichier
contient le produit : 19/20 liens, 13/20 photos ; Sikament MFD-1 A introuvable ; aucun prix lu —
prix confidentiels) ; **ALZO** une seule fiche (`/francais/gamme-d-articles/saturn-s-simple/`) et sa
photo pour les 168 articles Saturn S ; **EFCO** `script/fetch_efco_media.py` (boutique efco.swiss, recherche
par n° d'article, retenu seulement si le n° figure dans le bloc produit : 345/347 pages + photos 300x300, les
51 photos déjà présentes sont conservées ; les liens de variantes portent leurs paramètres `?…=`) ;
**HILTI** simple lien de recherche `hilti.ch/fr/search?text=<n° article>` (site protégé par un script anti-robot,
API interne inaccessible : ni page exacte ni photo ; recherche non vérifiée côté navigateur). Photos HILTI fournies à la main (captures du site hilti.ch dans un classeur Excel, rattachées par le titre visible) : 12 articles (5 meules DG-CW, 6 lames de scie sabre P — une photo par longueur —, mèche TE-CD 14/37), `hilti-<n° article>.jpg` ou `hilti-lame-pNN.jpg`. Nouveaux articles : relancer le script puis fusionner
`ficheUrl`/`image` dans le JSON.

## Photos « Matériel Induni » (catalogue dépôt logistique, PDF 25.02)

195 des 997 articles Matériel Induni ont une photo extraite du PDF « Catalogue Dépôt 25.02 »
(`public/images/products/induni-<page>-<n>.jpg`, 57 fichiers, ≤ 480 px). Aucun article ajouté : seules
les lignes du PDF retrouvées dans notre catalogue (nom exact ou proche ≥ 0.85, 626/997) reçoivent une photo.
Le PDF ne place qu'une photo par bloc de lignes (souvent hétérogène : la fontaine à eau en face des
chauffe-gamelles) : chaque photo a été contrôlée à l'œil et limitée aux libellés qu'elle montre vraiment
(règles par photo, ex. « Cône de signalisation », « Mèche SDS-plus »). Les conteneurs, machines et
locations du PDF ne sont pas dans notre catalogue. Nouveau PDF : refaire l'extraction (`pdfimages`,
`pdftohtml -xml` pour les positions) et le contrôle visuel — ne jamais attribuer une photo de bloc à tout le bloc.

## Leuba HIAG : bois au PAQUET (pas au m³)

Les 8 articles Leuba tarifés au m³ (carrelets/planches de coffrage, plateau bois C24)
sont au paquet : prix paquet = prix m³ × (ép × larg × long × « Pcs/pqt N »), unité
`paquet`, descriptif « Prix au paquet (N pcs = x m³, soit CHF y/m³) » (migration
`LeubaHiagPricesPerPaquet` + `catalog_products.json`). Les équivalences HGC (m³) sont
conservées : `comparablePrice()` reconvertit le paquet en m³ (`paquetVolumeM3`) pour
l'affichage du comparatif, et `cartEquivalenceGroups` n'accepte que des équivalents de
MÊME unité (jamais comparer 1 m³ à 1 paquet). Anciennes commandes Leuba : quantité en
m³ au prix m³ (lignes inchangées), mais le produit porte maintenant l'unité « paquet ».

## Navigation : flèche « retour » du navigateur

Dernier `<script>` de `catalogue.html` : `render()` est enveloppée — chaque changement
d'écran (`state` + contenu de `#searchBox`) fait un `history.pushState`, un simple
re-rendu n'ajoute rien, la frappe dans la recherche fait un `replaceState` ; `popstate`
restaure `state` et la recherche puis re-rend (sans repousser d'entrée) et ferme
panier/fenêtres. Un nouvel écran qui n'utilise pas `state`/`render()` (ex. écrans
construits directement dans `#app`) n'a pas d'entrée d'historique propre.

## Bois & Coffrage : libellés Planche / Carrelet / Plateau bois C24

Plus de « Carrelets / planches de coffrage » : rubrique « Planches de coffrage »
(27x…, 40x… → désignation « Planche de coffrage … »), rubrique « Carrelets » (80x120,
80x160 → « Carrelet … ») et « Plateau bois C24 » (ex-« Bois C24 »), HGC et Leuba
(migrations `RenameCarreletsPlanchesToPlanche`, `RenameBoisC24ToPlateauBoisC24`, JSON
du catalogue et liste `subs` de « Bois & Coffrage » dans `catalogue.html`). Les
références d'article ne changent jamais.

## HGC : « Enlèvement dépôt » (production)

Case `#hgcPickupToggle` dans le panier (visible seulement pour HG COMMERCIALE,
`hgcPickup()`), décochée à la vidange du panier : `transportDetailsInduni`
renvoie 0 (transport fixe, carburant et grue), `transportHtmlInduni` /
`transportLineItemsInduni` suivent. L'information voyage via `Order#pickup`
(colonne booléenne, posée par `Api::OrdersController#create` uniquement pour
HG COMMERCIALE) : le PDF serveur (`bon_de_commande.html.erb`) et l'aperçu client
(`buildOrderHtml`) affichent « ENLÈVEMENT AU DÉPÔT PAR INDUNI » à la place de
l'adresse de livraison, et l'e-mail par défaut le précise. Adresse du dépôt HGC
volontairement absente (non communiquée).

## Droits d'affichage « Validation de commande » / « Activer les alertes »

`User#can_validate_orders` et `#can_enable_alerts` (défaut vrai : l'interface
existante est conservée), cases dans Admin > Droits (`new`/`edit`), exposées par
`/api/me` (toujours vraies pour un admin) et appliquées dans `catalogue.html`
(`orderApprovalsNavLink`, `pushNotifBtn` via `_hidePushBtn`). Effet purement
d'interface : les liens Approuver/Refuser des e-mails et les abonnements push
déjà créés continuent de fonctionner.

## Profil « Formation : vue Contremaître » (production)

Profil admin (`TestProfilesController::TRAINING_PROFILE`) pour former en production : vue Contremaître, interface de
PRODUCTION (panier unique : ni sélection multi-fournisseurs ni saisie vocale, ni onglet Réceptions), aucun e-mail
fournisseur (mêmes garde-fous que l'environnement test), bandeau « FORMATION ».

## Sélection multi-fournisseurs (environnement test uniquement)

Dernier `<script>` de `public/catalogue.html` (préfixe `smart*`), activé par
`smartBuyInit()` seulement si `perms.test_profile` (menu Admin > « Environnement test : Développement (admin) », qui garde tous les droits admin — `dev_mode` —, ou vues Contremaître/Conducteur
de l'environnement test admin). Cases « Ajouter à la sélection » sur les fiches
(`productCard`/`productCardFast` enveloppées), panier flottant 🧺, optimiseur
client-side : chaque besoin = ses équivalents (`equivalenceKey` + même unité),
coût d'un groupe fournisseur = `transportLineItemsInduni` (donc toute nouvelle
règle de transport y est reprise automatiquement), recherche exhaustive
(≤ 20'000 combinaisons) sinon recherche locale. Envoi = un `POST /api/orders`
par fournisseur (le serveur recalcule seuils d'approbation/numérotation), seule
saisie : date de livraison (+ conducteur si non déductible du chantier).
Règles : catalogue dépôt (EFCO, HILTI, Matériel Induni) exclu ; fournisseurs à
prix confidentiel jamais comparés (fournisseur imposé, prix 🔒) ; prix
re-téléchargés (`/api/products`) avant calcul et avant envoi ; zones Canplast/
Soreval inconnues = hypothèse prudente signalée ET envoi bloqué.

Analyse Supply Chain du module (`smartSupplyChainHtml`, méthode de l'agent
« Expert Achats, Supply Chain & Optimisation logistique », voir `docs/agents/`) :
scénarios + coût complet, flux, franco manquant, risques, robustesse (tolérance
`SMART_ROBUST_TOLERANCE` = 3 % [H]), plan d'action, KPI. Elle n'utilise que des
données existantes ; ne jamais y inventer distance, OTIF ou capacité.

**Environnement test = aucun e-mail au fournisseur.** `Api::OrdersController#create`
force `to` = `Api::TestProfilesController::TEST_RECIPIENT` (pomontaut@induni.ch),
supprime les copies (technicien…), préfixe l'objet « [TEST] » et redirige la
demande d'approbation vers la même adresse, quel que soit le `to`/`cc` envoyé par
le navigateur (profils Contremaître, Conducteur et Développement). Les commandes de
test sont néanmoins enregistrées (Dashboard/Analyse). Dans la sélection
multi-fournisseurs : date de livraison PAR commande (`SMART_DATES`), zone Soreval/
Canplast modifiable, fournisseur imposé par ligne (`SMART_OVERRIDE`), quantités et
retrait de lignes éditables dans la page.

## Réception de commande et appels de livraison (environnement test uniquement)

Bouton « 📦 Réceptions 🧪 » (`recInit()`, dernier `<script>` de `catalogue.html`, préfixe `rec*`, vue
`state.view === 'receptions'` branchée dans `render()`), visible seulement dans « Environnement test : Développement » (`perms.dev_mode`),
pas dans les vues Contremaître / Conducteur ; `Api::ReceptionsController` (`/api/reception/*`) refuse (403) hors dev_mode. La commande d'achat =
la commande de l'e-shop (pas d'ABACUS), périmètre `Order.visible_to`. Types `OrderReceptionTracker::TYPES` :
C1 diffus (< 5'000 CHF), C2 livraison unique, C3 multijours, C4 multirotations (programme journalier =
`DeliveryCall#slots`), C5 prestation/sous-traitance (réception par avancement %, `Reception#progress_percent`) ;
type proposé automatiquement (C2 pour un fournisseur à prix confidentiel, jamais de seuil exposé), modifiable
(`Order#reception_type`). Modèles : `DeliveryCall`(+`Line`) = appel de livraison, `Reception`(+`ReceptionLine` livré/
accepté) = un BL/camion, `ReceptionScan` = scan/photo de BL **stockée en base** (JPEG/PNG/WebP/PDF ≤ 8 Mo, 10
max ; photos réduites à 1800 px côté navigateur), `Order#invoiced_at` = Facturé. Suivi calculé par
`OrderReceptionTracker` (Commandé / Planifié / Livré / Accepté / Restant / Facturé). Aucun prix n'est exposé.
Tables sans clé étrangère SQL : la purge Admin > Commandes les nettoie elle-même. Pour sortir du test :
retirer le garde `require_test_environment` et rendre le bouton visible à tous.

## E-shops Tinguely (VD) et SGTT (GE) — en production

Prestations d'aspiratrice/pompage/transport de déchets (4 articles chacun, dans
`db/seed_data/catalog_products.json`). Mis en production : `Supplier::TEST_ONLY_NAMES`
est vide (le masquage hors mode Développement reste en place pour un futur e-shop en test) et la
couverture d'accueil n'exige plus `perms.dev_mode`. Visibles selon `effective_visible_suppliers`
(cocher le catalogue dans Admin > Utilisateurs en cas de restriction). Réservés à un canton via
`Supplier#visible_cantons` (Tinguely = VAUD, SGTT = GENEVE), contrôlé avant
envoi par `supplierCantonGuardInduni` (bloque si le canton du chantier diffère,
confirmation s'il est inconnu). Tinguely : prix = tarif − rabais 8 % déjà
appliqué (PU catalogue rappelé dans le descriptif) + ASTAG 4.2 % ajouté en frais
annexe (`transportDetailsInduni`/`Html`/`LineItems`, base = montant net : [H]).
SGTT : aucun frais annexe (transport compris dans les forfaits). Commande SGTT hors transport de déchets (SGTT-02) : `environnement@edaphos.ch` ET `lcaron@induni.ch` toujours en copie, en dur (`Supplier::EDAPHOS_CC_EMAILS`, ajoutés côté serveur dans `Api::OrdersController#create` et préremplis dans `catalogue.html`) ; jamais en environnement test. E-mails de
commande non communiqués : à saisir dans Admin > Fournisseurs avant tout envoi.
Exclus de la sélection multi-fournisseurs (prestations).

## HGC : fiche article et stock (hgc.ch)

Sur chaque fiche HG COMMERCIALE (`stockStatusBadgeHtml` → `hgcSheetLinkHtml`) : lien
« Fiche HGC » (`hgc.ch/fr/search?text=<n° article>` redirige vers la fiche) et bouton
« Stock HGC (NPA 1213) » → `GET /api/hgc_stock/:article[?zip=]` (`HgcStock`, cache 15 min).
Pas d'API HGC : la fiche embarque `stockLevelStatus` calculé pour le NPA du cookie anonyme
`hgc.anonymousZipCode` (défaut `HGC_STOCK_ZIP`=1213), lu par scraping — fragile si HGC change
son site ; en cas d'échec le bouton affiche « indisponible » sans bloquer. Statut
purement informatif, jamais utilisé pour bloquer une commande.

## Nomenclature Induni (bibliothèque d'articles, admin seulement)

Menu Admin > « 📚 Nomenclature Induni » (`showNomenclatureInduni()`, `state.view === 'nomenclatureInduni'`,
dernier bloc avant `confirmNomenclature` dans `catalogue.html`) : une ligne = un article Induni (n° compta,
segmentation 1-3, n° de référence INDUNI + désignation) rattaché à l'article d'UN fournisseur (référence,
désignation, unité de prix) ; plusieurs fournisseurs = plusieurs lignes de même référence INDUNI. Table
`nomenclature_entries` (`NomenclatureEntry`), alimentée par `catalog:seed` depuis
`db/seed_data/nomenclature_induni.json` (clé référence INDUNI + fournisseur + référence fournisseur ; le JSON est la
source de vérité : le seed crée/met à jour ET supprime les lignes absentes, n° renumérotés compris). API
`GET /api/nomenclature_induni` (`Api::NomenclatureInduniController`, 403 hors `admin?`, AUCUN prix) ; colonne ✓/⚠
= la référence fournisseur existe encore au catalogue (`Product`). Filtre multi-mots + export CSV (« ; », UTF-8 BOM).
À ne pas confondre avec « Gestion nouveaux articles » (`/api/nomenclature`, classement des articles issus d'un
import de devis, profils achats). Ajouter des articles = régénérer le JSON depuis le classeur « Nomenclature INDUNI » :
`python3 script/build_nomenclature_json.py <classeur.xlsx>` (feuille « Base article », **toutes les lignes avec un n° INDUNI sont
intégrées** — option `--only-oui` pour ne reprendre que la colonne A = « oui » ; colonnes B n°compta, C-E segmentation 1-3, F n° INDUNI, G désignation INDUNI, H-J fournisseur,
K unité, **L mots clefs de recherche** séparés par « ; ») puis déployer. Numérotation INDUNI : 9 chiffres FF SS NNNNN, séquentielle
dans chaque sous-famille dans l'ordre de la segmentation ABACUS (catégorie → dimension) ; segmentation 1-3 = Famille / Sous-famille /
Catégorie de la base ABACUS ; colonne M « Libellé ABACUS » = famille d'achat + dimension.
**Mots clefs de recherche (colonne L)** : `NomenclatureEntry#search_keywords`, exposés par `/api/products` en `induniKeywords`
(et `searchKeywords` côté admin) et indexés dans la recherche du catalogue (`productTextV49`, `searchHaystackInduni`) avec le n° et
la désignation INDUNI : un utilisateur qui tape un de ces mots (« culotte », « raccord en Y », « clapet anti-retour »…) retrouve l'article.
Sur les fiches : `/api/products` ajoute `induniReference` / `induniDesignation` (jointure fournisseur + référence, sans prix,
pour tous les utilisateurs) ; `induniRefHtml()` les affiche en petit sous le n° d'article (`productCard`, `productCardFast`) et
`productTextV49` / `scoreProductV49` les indexent : le n° INDUNI sert à la recherche.

## Agent « Nomenclature articles INDUNI » (traitement d'un catalogue, administrateur seulement)

Dans Admin > Nomenclature Induni, encadré « 🤖 Agent… » : liste déroulante des catalogues NON entièrement traités (`NomenclatureProposal.catalogs_to_process` =
fournisseurs dont des articles n'ont pas de `NomenclatureEntry`), puis tableau article par article : classement ABACUS proposé (n° compta › famille › sous-famille ›
catégorie › **libellé**), désignation INDUNI modifiable, référence INDUNI, équivalences des AUTRES catalogues (seulement s'il y en a), ✓ Valider.
Nomenclature ABACUS = `db/seed_data/abacus_nomenclature.json` (`AbacusNomenclature`, script `script/build_abacus_json.py` depuis « Base Articles pour import
ABACUS », feuille « Simple »). `nomenclature_entries.segmentation4` = Libellé ABACUS (colonne ajoutée à l'écran et au CSV ; `script/backfill_nomenclature_libelle.py`
l'a rempli pour 389/988 lignes existantes, le reste à compléter). Propositions HGC (1370 lignes : niveaux 1-4, n° compta, correspondance Exacte / Proche / Hors base) =
`db/seed_data/nomenclature_proposals_hgc.json` (`script/build_nomenclature_proposals.py`) ; autres catalogues : classement deviné par `AbacusNomenclature.search`
(toujours « Proche — à valider »). **Référence INDUNI = FF SS NNNNN, JAMAIS le format `IND-…` de la spécification de l'agent** : FF = 2 premiers chiffres du n° compta, SS =
code déjà utilisé par la sous-famille (lu dans les références existantes ; sinon rang alphabétique ABACUS s'il est libre pour ce FF), NNNNN = suivant dans FF+SS ;
attribuée seulement à la VALIDATION (`NomenclatureProposal#validate!`), ou reprise d'un équivalent déjà numéroté (case « Reprendre la réf. »). La désignation garde le format
fixe (`NomenclatureAgent::Designation`, voir `docs/agents/agent_nomenclature_articles_induni.md`) ; seul « ✎ Ce n'est pas la bonne nomenclature » (indication libre →
autres lignes ABACUS, `POST …/proposals/:id/reclassify`) change le classement. Les lignes validées ont `source: "agent"` : `NomenclatureEntry.seed_from_json!` ne les supprime pas
(il ne resynchronise que `source: "seed"`). Validation impossible tant que le classement n'est pas une ligne ABACUS exacte. Aucun prix n'est lu ni exposé.
**Apprentissage** (`NomenclatureAgent::DesignationLearner`, appelé par `validate_proposal`) : quand l'administrateur valide une désignation qu'il a CORRIGÉE (par rapport à la proposition
initiale, colonne `proposed_designation`), la même correction (mots retirés / ajoutés / remplacés) est appliquée aux propositions SIMILAIRES encore à traiter = même structure de désignation, seuls les
nombres changent (« TUBE PVC SN4 D110 L5.00m » → « …D125… »), les nombres de l'article validé repris dans un mot ajouté étant remplacés par ceux de l'article similaire. Jamais touchées : propositions
déjà validées et désignations corrigées à la main. La réponse de la validation renvoie `similarUpdated` (toast + rechargement de la liste). Le n° INDUNI prévu est recalculé au chargement suivant.

## Agent d'usage de l'e-shop (administrateur seulement)

Menu Admin > « 🕵️ Agent d'usage » (`showUsageAgent()`, `state.view === 'usageAgent'`, dernier `<script>` de
`catalogue.html`, préfixe `usg*`). Mesure, pour les utilisateurs **hors administrateurs et service achats**
(`User#usage_tracked?`), les ouvertures de l'e-shop, le temps actif, les clics, les mots tapés (premiers mots),
la navigation et les parcours jusqu'au panier (durée, clics, moyen : barre de recherche / liste-entonnoir / images).
Tables `usage_sessions`, `usage_events`, `usage_reports` ; `Api::UsageController` (`POST /api/usage/events` utilisateurs
suivis ; `GET /api/usage/report`, `POST /api/usage/send_report` admin) ; calcul et e-mail du soir dans `UsageReport`
(`run_due!` : thread Puma, 16h00 Zurich, jours ouvrés hors fériés genevois (`UsageReport.geneva_holidays`), une fois par jour avec activité, `USAGE_REPORT_AUTO=false` pour couper).
Un nouvel écran de l'e-shop doit passer par `state`/`render()` pour apparaître dans le suivi de navigation. Détail :
`docs/agents/agent_usage_eshop.md`.

## Agent « moteur de recherche » (chat administrateur) et mémoire de recherche

Bouton « 🔎 Agent recherche » (administrateurs réels hors profils test, dernier `<script>` de `catalogue.html`, préfixe `srch*`) :
chat (`Api::SearchAgentController`, `SearchAgent`) qui mémorise synonymes et mots clefs supplémentaires par article
(`SearchMemory`, tables `search_memories` / `search_agent_messages`). Appliqué tout de suite à tous : synonymes via
`GET /api/search_memory` (injectés dans `SEARCH_SYNONYM_MAP_V49`), mots clefs fusionnés dans `induniKeywords` de `/api/products`.
Lit les retours de l'agent d'usage (« bilan », « suggestions » = mots clefs d'après les parcours réels). « teste … » lance le
vrai moteur du navigateur. Français libre via l'API Claude (`SearchAgent::Brain`, outils, `ANTHROPIC_API_KEY`) avec repli sur commandes fixes ;
**règles de classement** (`SearchMemory.rules_json`, `srchRuleBonus` enveloppe `scoreProductV49`, règles intégrées drainage/structuré) ; le navigateur envoie à
l'agent le contexte mesuré du moteur (`srchEngineContext`) pour les « pourquoi ». Détail : `docs/agents/agent_moteur_recherche.md`. La « Recherche guidée » (menu déroulant
catalogue › famille › sous-famille, `renderFunnelWidget`) est aussi présente sur la page d'un groupe de familles HGC
(ex. Canalisation).

## Indicateurs (administrateurs seulement) : construction de l'e-shop, commandes, utilisation

Menu Admin > « 📊 Indicateurs » (`showIndicators()`, `state.view === 'indicators'`, dernier `<script>` de `catalogue.html`, préfixe `ind*`,
graphiques SVG) ← `GET /api/indicators?from=` (`Api::IndicatorsController`, admin). **Construction** (table `eshop_metrics`, `EshopMetric`,
un relevé par jour) : références articles (avec une famille), articles en équivalence (clé partagée par ≥ 2 catalogues) et %,
articles avec n° + désignation INDUNI et %, catalogues fournisseurs, photos et %. L'historique depuis le 1er octobre est reconstitué depuis
git (`python3 script/build_eshop_metrics_history.py` → `db/seed_data/eshop_metrics_history.json`, nécessite `git fetch --unshallow`),
semé par la migration ; les jours suivants sont mesurés en direct (thread Puma toutes les 30 min, `EshopMetric.snapshot!`, la dernière valeur
du jour fait foi). **Commandes** : par jour de création (Zurich) hors commandes d'essai `[TEST]`, avec cumul. **Utilisation** : séries
journalières de l'agent d'usage (`UsageReport.build`).

## Note de marché PowerPoint (GC / BAT)

Boutons « 📊 Note de marché PowerPoint » en tête de Analyse achat > Indicateurs de marché
(`downloadNoteMarche('GC'|'BAT')` dans `catalogue.html`). Génération 100 % navigateur, en un clic :
`public/note_marche_pptx.js` (`NoteMarchePptx.generate`) + `public/jszip.min.js` (JSZip 3.10.1, copie locale)
reprennent le modèle `public/templates/modele_induni.pptx` (diapos d'origine supprimées, couverture / chapitres / pages
« Vierge Light » du modèle) et les données déjà exposées à l'écran (KBOB, Brent, EUR/CHF, ASTAG, Canplast,
`acier_armature_prices.json`, captures `market_charts/ferraille_turquie.png` et `zinc.png`). Sections : 1 énergie – matières
premières (identique GC/BAT), ASTAG (diesel) dans la section 1 avec Brent, gaz et électricité, 2 taux de change + acier d'armature (+ Canplast, GC et BAT : courbes d'évolution pour tuyaux de drainage PVC `A1, A2, A3`, canalisation PE `D1, D3, D4, D8` et canalisation PP `F5`, les autres familles restent en tableau), 3 produits finis
KBOB (listes `PRODUCTS` : GC = béton frais, carrelets, tuyaux plastique, non-tissés ; BAT = ciment, béton frais, planches,
bitume d'étanchéité, tuyaux plastique, isolant), 4 recommandations (règle automatique ±3 % sur 3 mois, pas de prévision
inventée). Aucun prix fournisseur ni prix confidentiel. Ajouter un indicateur = l'ajouter dans `buildSpec`.

## Langues de l'interface (drapeaux FR / ES / IT / PT / EN)

`public/i18n.js` (moteur) + `public/i18n_dict.js` / `i18n_dict_categories.js` (dictionnaires, colonnes
`[fr, en, es, it, pt]`), chargés en dernier dans `catalogue.html`. Le français reste le texte source : la page
n'est PAS réécrite, les nœuds texte et les attributs `placeholder`/`title`/`alt` sont traduits au vol (y compris
le contenu construit par `innerHTML`, via `MutationObserver`) ; 🇫🇷 restitue l'original. Choix mémorisé
(`localStorage.eshopLang`), drapeaux SVG `public/flags/*.svg` (les emoji-drapeaux ne s'affichent pas sous Windows),
posés à droite de la barre de recherche. Trois niveaux : `E` = texte entier, `P` = motifs avec capture `$1`
(phrases à valeurs variables, ex. « 12 articles · … »), `F` = fragments (à éviter : risque de toucher des noms
d'articles). Une liste « A · B · C » est traduite élément par élément. **Un nouveau texte d'interface en français =
une ligne dans le dictionnaire**, sinon il reste en français dans les autres langues (aucune erreur). Restent
volontairement en français : noms d'articles/descriptifs, bon de commande PDF et e-mails fournisseurs (`textarea`,
valeurs saisies, `buildOrderHtml`), pages `/admin`, modules admin/analyse de marché. Un `translate="no"` exclut un bloc.

## Matériel Induni : arborescence Famille › Sous-famille › Détail

Réorganisé selon la liste d'Achats (12 familles : Lubrifiants et contenants, MATERIEL DU COMMERCE, Coffrage / accessoires,
MATERIEL DE CHANTIER, GAZ, ELECTRICITE, OUTILLAGE, MANUTENTION/LEVAGE, CONSOMMABLES, SECURITE/PROTECTION,
SIGNALISATION/CLOTURE/GESTION TRAFIC, Publicité). Dans `catalog_products.json` : `famille` = nouvelle famille, `sousFamille` =
ancienne famille (ex. « Echelle », « Protection des mains »), `sousSousFamille` = ancienne sous-famille (détail). Aucune référence
ni prix modifié. « Electricité » devient « Equipement Électrique ». Le seed (`upsert_all`) propage le changement au déploiement.
Script idempotent : `python3 script/reorganize_materiel_induni.py db/seed_data/catalog_products.json` (l'arbre `TREE` y fait foi).

## Accueil : EFCO, Matériel Induni et HILTI en cartes directes

Le dossier intermédiaire « Dépôt INDUNI » (`showDepotInduni`/`renderDepotInduni`) n'est plus affiché : `renderHome()` montre
directement les cartes EFCO, Matériel Induni et HILTI (chacune selon `canSee`). Les fonctions du dossier restent dans le code, sans lien.

## Photos web « Matériel Induni » (lot pilote, environnement test)

Photos de type représentatif (confiance B) trouvées sur des sites de fabricants/revendeurs pour des articles
Matériel Induni sans photo : `public/images/products/web-<n° article>.jpg` (≤ 600 px), `image` renseigné dans
`catalog_products.json`, sources dans `docs/photos_materiel_induni_web.md`. **Visibles seulement en mode
Développement** : `Api::ProductsController#visible_image` renvoie `image: nil` pour tout `/images/products/web-*`
hors dev_mode (les autres photos ne sont pas concernées). Pour ouvrir à tous : retirer ce masquage. Règle : une
photo fausse est pire que pas de photo (contrôle visuel de chacune ; panneaux routiers, pièces spécifiques et
articles internes laissés sans photo). 53 articles au total (18 du pilote + 35 du 2e lot) ; le reste de l’effort est à valider.

## Devise du panier (CHF / EUR / USD)

Liste « Devise » dans le panier (`#cartCurrencySel`, `cartCurrency`, CHF par défaut, remise à CHF à la vidange).
Tout le calcul reste en CHF : `fmt` ne convertit que pendant `updateCart` / `buildOrderHtml` (`_fmtCurrency`).
Cours = dernier point de `public/eurchf_rates.json` / `usdchf_rates.json` (CHF pour 1 unité, indicatif, hebdo).
À l'envoi, le navigateur convertit prix unitaires et `extra_charges` (`fxConvert`) et envoie `currency` ;
`Api::OrdersController#create` valide la devise, prend SON cours (`Order.chf_rate_for`) → `Order#currency`/`chf_rate`
(déjà existants : prix stockés dans la devise, `total_chf` pour Dashboard), calcule les seuils d'approbation en CHF
et reconvertit les prix Matériel Induni reconstitués du catalogue. Prix confidentiels : CHF forcé (liste grisée, et
côté serveur). PDF serveur et e-mails affichent la devise de la commande + note de cours. Hors périmètre : sélection
multi-fournisseurs (CHF), seuils de franco du texte des frais (restent en CHF).

## Article générique (Conducteur de travaux, Contremaître, Chef d'équipe + administrateurs)

La tuile « ＋ Article générique » (listes d'articles, `genericModal`/`addGeneric`) n'apparaît que si `/api/me`
renvoie `can_generic_article` (`User#can_generic_article?` = administrateur, ou `job_function` CONDUCTEUR DE TRAVAUX / CONTREMAITRE / CHEF D'EQUIPE ; en
environnement test : vues Conducteur, Contremaître, Formation et Développement). La tuile est aussi ajoutée à chaque niveau catalogue › famille ›
sous-famille (dernier `<script>`, enveloppe de `render`). Les lignes sont envoyées avec `generic: true` ; `Api::OrdersController#create` refuse
(403) hors de ces profils et pour un fournisseur à prix confidentiel, et remplace la référence par `GEN-<hash>`
(désignation + référence saisie) pour ne jamais retomber sur un vrai article du catalogue.

## Import soumission (environnement test « Développement » uniquement)

Bouton « 📑 Import soumission 🧪 » (`soumInit()`, dernier `<script>` de `catalogue.html`, préfixe `soum*`, vue `state.view === 'soumission'`
branchée dans `render()`), visible seulement si `perms.dev_mode`. `Api::SoumissionImportsController` (`POST /api/soumission_imports`,
`/price`, `/learn`) refuse (403) hors dev_mode. Un PDF de soumission (format CAN, outil « gestion soumission ») est lu par
`SoumissionExtractorService` (API Claude, positions SURLIGNÉES : jaune = fourniture, autre = fourniture et pose), puis
`SoumissionPricer` (« agent chiffreur », déterministe) propose ≤ 3 articles par position : score pondéré des mots (nombres/dimensions
double poids), nourri par `SearchMemory` (synonymes, mots clefs), `NomenclatureEntry#search_keywords` et la mémoire propre
`SoumissionMatch` (✓ validé = proposé en tête, ✗ refusé = plus jamais proposé pour cette désignation). Total = prix × quantité
seulement si l'unité est la même (sinon « unité ? »), hors transport. Statuts : Chiffré (≥ 85 % ou appris) / À valider / À demander.
**Prix confidentiels (Sika…) : prix et total toujours nil, mention « accords cadre »**. Pour sortir du test : retirer `require_dev_mode`
et rendre le bouton visible. **Aperçu de la position détectée** : le PDF reste dans le navigateur ; `pdf.js` en copie locale (`public/pdf.min.mjs` + `pdf.worker.min.mjs`, v4.7.76,
Apache-2.0, chargé à la demande), page annoncée par l'IA (`page`), texte de la désignation retrouvé via `getTextContent` (sinon recherche sur les autres pages),
page recadrée avec cadre rouge (vignette + agrandissement au clic). **Recherche dans la ligne** (« 🔍 Autre article ») : moteur de l'e-shop côté navigateur
(`PRODUCTS` + `scoreProductV49`, 8 résultats) ; « Choisir » = choix manuel (statut À valider, `★`), puis ✓ l'enseigne à l'agent (`/learn`). Prix
confidentiels : `PRODUCTS.confidential` → 🔒, jamais de prix. Pas encore fait : lien direct avec l'outil `GESTION-SOUMISSION` (React, local) et transport rendu chantier.

## Vue « Amazon » (environnement test « Développement » uniquement)

Bouton « 🛒 Vue Amazon 🧪 » (`amzInit()`, dernier bloc `<script>` de `catalogue.html`, préfixe `amz*`, `state.view === 'amz'` branché dans
`render()` seulement si `perms.dev_mode`). Rayons (`RAYONS`, regroupement par regex des `famille`), filtres fournisseur à gauche, tri par prix,
fiches en liste avec quantité + « Ajouter au panier » (`addCart` existant : un panier = un seul fournisseur, confirmation avant de le vider),
équivalents d'autres fournisseurs (`equivalenceKey` + même unité, jamais pour un prix confidentiel). La barre de recherche du haut sert de
recherche (`scoreProductV49`). Aucun prix confidentiel affiché (`priceHtml`). Pour ouvrir à tous : retirer le garde `dev_mode`.

## Article « +1 » (suggestions d'articles associés)

`addCart` appelle `suggestFittingForPipe` (coude proposé avec un tuyau de canalisation) puis, si rien n'est affiché,
`suggestCompanionsInduni(p)` (dernier bloc `<script>` de `catalogue.html`, tableau `RULES`) : même fournisseur uniquement, jamais d'ajout sans
clic, pas de suggestion si le panier contient déjà un article du lot. Règles : Protection Câbles tube → coudes de MÊME diamètre exact ;
HGC treillis → distanceurs/cales/ligatures ; Swisspor étanchéité liquide → outillage ; Swisspor BIKUTOP → accessoires toitures plates ;
caniveau ACO Multiline cadre ↔ grille de la MÊME série (V100/V200) ; saut-de-loup → grille caillebotis + fixations ; regard/anneau CreaBeton →
cadre, couvercle, échelle ; anneau/cône HGC → regard en fonte ; tuyau béton HGC **avec fond** Ø30-100 cm → grille nid d'abeille et couvercle fonte B125 (≈ 3 t) de MÊME diamètre exact (Ø cm = type NNN ; Ø125+ : pas de grille, repli sur les anneaux) ; tuyau béton HGC (rond/ovale) → anneaux de regard (ronds/ovales) ; EFCO mousse ↔ pistolet ; MBT Net-Form → clous ; briques/plots/linteaux → accessoires
de maçon ; mortiers/ciments → accessoires béton ; Swisspor toitures végétalisées → accessoires (4 articles + « Voir tous »). Nouvelle règle = une entrée dans `RULES` (n'associer que des familles vérifiées dans le catalogue).

## HGC : famille « Panneaux décoratifs » (Forex Classic)

Famille HGC `Panneaux décoratifs` › sous-famille `Forex Classic` : 26 panneaux PVC durs blancs film 1 côté (2 à 19 mm ; 3050x1220/1560/2030 et
2500x1220 mm ; art. 100121413…100121438 et 100132533), prix net au **m²** (unité `m2`, comme les OSB), saisis d'après les captures du site HGC
(prix barrés = prix catalogue, non repris). Pas de photo (icône 🎨). Déclarée dans `catalogue.html` (carte de famille + `HGC_SUB_ORDERS`),
`i18n_dict_categories.js` et le rayon « Coffrage & bois » de la vue Amazon. L'art. 100121426 n'existait pas dans les captures. Un nouveau format :
ajouter une ligne dans `catalog_products.json`.

## HGC : plots pleins rangés dans « Brique creuse ciment »

Comme sur la fiche HGC « Brique en ciment creuse » (colonne Type plein/percé), les 12 articles « Plot plein DB » (100107604, 100120762-764,
100131134-139, 100131167, 100132240) sont dans Maçonnerie & Briques › Briques › « Brique creuse ciment » (19 articles avec les briques creuses) ; la
sous-famille « Plots » n'existe plus. Désignations, prix et références inchangés.

## HGC : « Armatures & Distanceurs & Goujons cisaillement »

La famille HGC `Armatures & Distanceurs` a été renommée `Armatures & Distanceurs & Goujons cisaillement` (JSON, carte de famille et
`HGC_SUB_ORDERS` de `catalogue.html`, dictionnaire de langues, règle « +1 » treillis) et reçoit la sous-famille `Goujons de cisaillement` :
6 goujons HED (art. 100037355, 100037357, 100037358, 100037400, 100037661, 100090480 ; Ø 20 à 28 mm ; prix à la pièce, d'après les captures du
site HGC, prix barrés non repris). Le nom de famille est la clé : le changer = adapter ces endroits.

## Catalogue Max Frank (prix nets, 2026)

Fournisseur `Max Frank` (Max Frank AG, Bösingen ; ajouté à `User::SUPPLIERS`, carte d'accueil, `SUPPLIER_INFO`, logo
`public/images/categories/maxfrank.svg` recolorisé en bleu foncé pour fond blanc). 118 articles du PDF « Dorn Max Frank 2026 » au **prix net**
(colonne « Netto Preis », rabais déjà déduit) : familles `Goujons Egcodorn` (DN, DQ, DND, INOX, DFR, galvanisés…), `Gaines Egcodorn`
(plastique, INOX, INOX carrées), `Egcopal` (LO/LF/HO/HF). Les 18 articles « Sur demande » (DN/DQ/DND ≥ 210, manchette coupe-feu R120, support de
cheville, Egcopal XL) ne sont PAS au catalogue (pas de prix). Dans le PDF, les libellés français des DND sont décalés d'un cran par rapport aux
n° d'article : le n° fait foi (CHDND120 = DND120 à 309.-). **E-mail de commande non communiqué : à saisir dans Admin > Fournisseurs avant tout
envoi** (sans adresse l'envoi échoue). **Transport « RPLP + transport » (pièces standards, `maxFrankTransport()` dans `transportDetailsInduni` /
`Html` / `LineItems`)** : **5.15 %** de la valeur nette du matériel dès **CHF 2'540** net, en dessous **forfait CHF 130** par point de déchargement / commande
(130 ≈ 5.15 % de 2'540) ; déchargement avec camion-grue CHF 50 facturé à part (non calculé) ; pièces spéciales non couvertes. Lecture de « toutefois en moins
130.- » du document Max Frank : en dessous du seuil. Renchérissement 2026 (PDF `Teuerungszuschlag`) : ne concerne ni Egcodorn ni Egcopal (seulement Egcobox
24 % puis 5 %, Pecafil 10 %, Zemdrain 10 %, distanceurs béton fibreux 2 %, Stremaform 2 %, Fradiflex 3 %, coffrages tôle profilée 10 %) :
aucune plus-value appliquée à ce catalogue ; si ces gammes sont ajoutées, majorer leurs prix du % indiqué (supplément variable, à reconfirmer).

## Catalogue Albanese (conditions d'achat INDUNI & CIE SA 2026-2027)

Fournisseur `Albanese` (Albanese Baumaterialien AG, Winterthur ; conditions valables jusqu'au 30.06.2027, paiement 30 jours net ; logo
`public/images/albanese.png`). 58 articles, UNIQUEMENT les catégories du PDF : 1 Technique de coffrage bord de dalle (`Coffrage bord de dalle` : AL-Fix
quattro, V-Max Board / WD / IT, MIDI Board, Picofix, équerres BEGO-Fix), 2 Technique d'ancrage, 3 butées RISA (`Butées et distanceurs de coffrage`),
5 Accessoires de coffrage (PDK, Speedy). Prix : **prix nets du PDF** tels quels ; pour les lignes « rabais en % », prix de LISTE de la boutique en
ligne (albanese.ch/online shop, ShopFactory, `product:price:amount`) × (1 − rabais), prix à la pièce (carton ÷ nb de pièces). AL-Fix quattro, ancre ASK,
RISA Excenter : prix « Moins » (hors palette entière), prix palette cité dans le descriptif. RISA : prix net « jusqu'à 30 cm » seulement. N° d'article
internes (ALFIXQ27, PDK449…) sauf V-Max / MIDI (n° du PDF ; 3998.28 et 3999.18 corrigent deux n° dupliqués/erronés du PDF). NON repris (pas de prix de
liste en ligne ou unité ambiguë) : BEGO ciment/Light/Allbord/ISOBORD, DILA-Profi, plaques et tubes de rallonge UNI-douille / V2A, V2A UNI-ancre, cônes
aimantés, soutien combi V, clé de coffrage, ancres de rocher/ascenseur, Waterstop, RISA ≥ 30 cm, outils et vêtements (rabais généraux 30 %/5 %).
**Frais de transport (règle déduite de 18 factures réelles oct. 2024 – nov. 2026, `albaneseTransport()` dans `transportDetailsInduni` / `Html` /
`LineItems`)** : dès CHF 1'500 net (observé : tout ≥ 1'647) « Transport Pauschal » **129.-** (les conditions 2026-27 annoncent 139.- dès 2'000.-, mais la
facture du 4.11.2026 est restée à 129.-) + surtaxe carburant/embouteillages sur ce forfait camion (+6 % en juin 2026 [TTD], +14 % en nov. 2026 [TTF] =
18.05 : valeur retenue 14 %, `ALBANESE_SURTAXE_RATE`, à réajuster aux prochaines factures) ; en dessous : « Transportanteil » colis variable (CHF 21 à 98, 4 à
10 % du net, aucun lien exact) estimé à **7 %** du net [H], plafonné à 129.-, sans surtaxe. Occasionnellement franco (colis express gratuit, ex. 298.- ou
750.- à prix spécial) ou « Express » +32.-/+40.-/+90.-/+120.- (non calculés). Palette spéciale consignée (Paletten-Verschlag 39.95, remboursable au retour) et
LSVA (0.-) non calculées.
Pas de photos. E-mail de commande = info@albanese.ch (pied de page du PDF), à confirmer.

## Photos et fiches : Max Frank et Albanese

**Max Frank** : 80 articles ont leur photo (`public/images/products/maxfrank-<famille>.jpg`, extraite à la main du PDF « Dorn Max Frank 2026 », une photo par bloc : DN,
DQ, DND, gaines plastique / INOX / INOX carrées, Egcopal LO/LF/HO/HF, agrandie ×2) ; les goujons DI/DFR/DFA/DFAB n'ont que des bandeaux 260×36 inutilisables :
pas de photo. `ficheUrl` (lien « Fiche article ») = PDF du site maxfrank.com : notices d'application Egcodorn DN/DQ, DND, Egcopal Ortbeton/Fertigteil, sinon la
brochure « Egcodorn goujons de dilatation » (goujons, gaines). **Albanese** : 52/58 photos (`albanese-<n° produit boutique>.jpg`, `og:image` de la fiche du
shop albanese.ch/online shop, ≤ 600 px, relues à l'œil ; AL-Fix LM, outil cônes aimantés et RISA Excenter sans photo exploitable) ; `ficheUrl` = section du
catalogue PDF Albanese (`albanese-katalog.pdf#page=7|45|61|78` : bord de dalle / ancrage / butées / accessoires, pages données par le site). Photos propriété des
fournisseurs, usage interne.

## Bandeau d'informations de l'accueil (nouveaux contrats / fonctionnalités)

Bandeau déroulant « INFOS » juste au-dessus du titre « Catalogues Achats Induni » (`newsTickerHtml()` dans `renderHome()`, liste `NEWS_INDUNI` =
`{from:'AAAA-MM-JJ', text}` dans `catalogue.html`). Chaque annonce s'affiche **21 jours** (`NEWS_DAYS`) à partir de `from`, puis disparaît seule ; le bandeau
entier disparaît quand il n'y a plus d'annonce active. Survol = pause, `prefers-reduced-motion` = texte fixe. **Nouvelle annonce = une ligne dans
`NEWS_INDUNI`** (supprimer les lignes échues à l'occasion). Règle éditoriale : uniquement nouveaux contrats et nouvelles fonctionnalités (jamais de nouvelles références/catalogues), textes courts, rien de confidentiel (pas de droits/profils ni de conditions détaillées). Annonces du 20.11.2026 : contrat Albanese 2026-27, suggestions « article + 1 » ; du 01.12.2026 : assistant « Aide » ; du 07.12.2026 : trombone 📎 du Dashboard.

## Temps d'enlèvement aller-retour (environnement test « Développement » uniquement)

Case « Enlèvement » du panier (HG COMMERCIALE et Matériel Induni seulement, `hgcPickup()`) : sous la case, ligne `#pickupTimeLine`
(`pickupTimeUpdateInduni()`, dernier `<script>`) = « ≈ 1 h 10 (aller + chargement 15 min + retour) », affichée seulement si `perms.dev_mode`
et un chantier est choisi. `GET /api/pickup_estimate?supplier=&chantier=` (`Api::PickupEstimatesController`, 403 hors dev_mode ; l'adresse du
chantier est relue en base parmi `Chantier.visible_to`, jamais prise du navigateur). Calcul dans `PickupEstimate` : géocodage geo.admin.ch (sans clé,
cache 30 j) ; si `GOOGLE_MAPS_API_KEY` est définie → Google Routes `TRAFFIC_AWARE` (aller = trafic actuel, retour = prévisionnel à l'heure d'arrivée au
dépôt + chargement), sinon estimation SANS trafic (ligne droite × 1.35 / 50 km/h [H], libellée « estimation sans trafic »). Chargement = 15 min
(`PickupEstimate::LOADING_MINUTES`). Adresse de départ = `Supplier#pickup_address` : `depot_address` (Admin > Fournisseurs > « Dépôt d'enlèvement », optionnel, prioritaire) sinon l'adresse de la fiche fournisseur (`address`/`postal_code`/`city`) ; aucune des deux = « adresse du
dépôt non renseignée ». Attention : l'adresse de la fiche HG COMMERCIALE est le siège de Zürich (Stauffacherquai 46) — saisir le dépôt genevois dans `depot_address` pour un trajet réaliste. Informatif : n'entre ni dans le prix ni dans la commande. **Sélection multi-fournisseurs** : case « 🏭 Enlèvement dépôt HGC » par commande HG COMMERCIALE (`SMART_PICKUP`, `smartSetPickup`) : coût recalculé sans transport
(`smartWithContext(...,pickup)`), temps affiché dans le groupe (`smartLoadPickupTimes`), `pickup:true` envoyé à `/api/orders`, date = « Enlèvement ». Pas encore fait : case « Enlèvement » pour les autres fournisseurs,
coût horaire de l'enlèvement dans l'optimiseur (l'enlèvement est choisi à la main, jamais décidé par l'optimiseur). Pour ouvrir à tous : retirer `require_dev_mode` et le test `perms.dev_mode`.

## Assistant d'aide et d'assistance technique (chat « 💬 Aide », production, tous les utilisateurs)

Bouton flottant bas-droite (`hlpInit()`, dernier `<script>` de `catalogue.html`, préfixe `hlp*`, appelé pour tout utilisateur connecté) → panneau de chat.
`POST /api/help/chat` (`Api::HelpController`, utilisateur connecté, 40 messages/heure/utilisateur) → `HelpAssistant` : API Claude
(`ANTHROPIC_API_KEY`, modèle `HELP_ASSISTANT_MODEL`) ancrée UNIQUEMENT dans `app/services/help_assistant/knowledge.md` (base d'aide en français :
**la mettre à jour à chaque changement d'usage**, signaler « version test » pour les fonctions réservées au mode Développement), sans accès aux prix ni aux commandes ;
sans clé ou en cas d'erreur : repli = 2 sections les plus proches de la question. Historique côté navigateur (`sessionStorage`), 12 derniers messages envoyés avec
l'écran courant (`hlpScreen`). Assistance technique : outil `create_support_ticket` (si l'utilisateur est d'accord) ou lien « 🛟 Contacter le support »
(`POST /api/help/ticket`) → `HelpMailer#ticket` vers `SUPPORT_EMAIL` (défaut pomontaut@induni.ch), reply-to = utilisateur, avec la conversation.

## Assistant vocal (environnement test « Développement » uniquement)

Bouton « 🎙️ Assistant vocal 🧪 » (bas-gauche, `voxInit()`, dernier `<script>` de `catalogue.html`, préfixe `vox*`, seulement si `perms.dev_mode`), TOUS les catalogues.
Dictée = Web Speech API (`fr-CH`, Chrome/Edge) ou saisie texte ; la phrase part à `POST /api/voice/interpret` (`Api::VoiceController`, 403 hors dev_mode, 120/h/utilisateur) →
`VoiceAssistant` : API Claude (outil `plan_actions`, `ANTHROPIC_API_KEY`, `VOICE_ASSISTANT_MODEL`) avec repli analyseur à mots clefs (`rule_based`) ; il renvoie des ACTIONS
(`search`, `pick`, `add_to_cart`, `set_quantity`, `set_zip`, `set_option` grue/enlèvement, `open_cart`, `validate_cart`, `confirm_yes/no`) exécutées côté navigateur avec
`PRODUCTS`/`scoreProductV49`, `addCart`, `setQty`, zones Canplast (`canplastNpa`), cases grue (`hgcCrane`/`canplastCrane`/`creabetonCrane`) et `checkout`. Garde-fous : aucune action
d'envoi n'existe (`validate_cart` ouvre le bon de commande, attend 400 ms après `closeCart` car son `history.back()` déclenche un `popstate` qui fermerait la fenêtre), aucun prix lu ni
affiché, changement de fournisseur = confirmation « oui », résultats ambigus = question (les consignes restantes sont gardées en attente). Un nouveau type d'action = `VoiceAssistant::ACTIONS`
+ `TOOL` + `sanitize` + `run()` de `catalogue.html`. Pour ouvrir à tous : retirer `require_dev_mode` et le garde `perms.dev_mode`.

## Structure commune Famille › Sous-famille (étape 1, 22.12.2026)

Principe : la sous-famille = TYPE d'article (jamais une marque) ; marque / gamme / diamètre = sous-sous-famille ; une même famille a les mêmes
sous-familles chez tous les fournisseurs ; le conditionnement qui change le produit est dans le nom (HGC « Béton sec en sac » / « Sables & graves » en sac ou
BigBag ≠ Soreval « Béton prêt à l'emploi » / « Sables & graves en vrac » : JAMAIS fusionnés). Étape 1 appliquée à HGC (Ciments & Bétons, Granulats & Agrégats,
Coffrage & Étaiement, Bois → **Bois & panneaux** [absorbe Bois & Coffrage et Panneaux décoratifs], Armatures → **Armatures, distanceurs & goujons**,
Isolation & Étanchéité éclatée en **Isolation** [EPS, XPS, Laine minérale…] et **Étanchéité**), Leuba, MBT, Soreval, Sika (adjuvants/cure/réparation → familles
Ciments & Bétons), GANAMAT, Max Frank (goujons/gaines/joints de dilatation) et Albanese (coffrage de bord de dalle, butées & distanceurs). La famille « Bois & Coffrage »
n'existe plus : bois de coffrage → Coffrage & Étaiement, bois de construction → Bois & panneaux. **Étape 2 (faite le 22.12.2026, volontairement prudente : seuls les noms sans risque pour la navigation)** :
Matériel Induni (familles en casse normale ; OUTILLAGE → `Outillage`, CONSOMMABLES → `Consommables`, électricité + gaz → `Équipement électrique & gaz`,
« Coffrage / accessoires » → `Coffrage & Étaiement › Accessoires de coffrage`), EFCO (sa famille unique éclatée en `Outillage` / `Consommables` / `Mastics & Colles` /
`Équipement électrique & gaz`, sous-familles inchangées sauf fautes « Spray de marquage », « Accessoires résine ») et HILTI (→ `Outillage`, sous-familles Forets/Burins/Disques/Lame/Meules
inchangées car la navigation 4 niveaux HILTI en dépend), `GEOTEXTILE` → `Géotextiles`, drainage unifié « Tuyaux de drainage » (PVC, PE/HDPE, PP), Préfa-béton HGC aligné sur CreaBeton
(`Anneaux de regard`, `Bordures & pavés`, `Grilles caillebotis & fixations` ; `Tuyaux & bordures béton` éclaté en `Tuyaux béton` / `Bordures & pavés`). Le script
`script/reorganize_materiel_induni.py` (arbre `TREE`) est OBSOLÈTE pour les noms de famille : ne pas le relancer tel quel.
**NON fait, à ne pas forcer** (la navigation, les photos et les règles en dépendent, sans doublon à harmoniser) : sous-familles Canalisations autres que le drainage
(HGC et Canplast ont déjà les mêmes noms), `Joint Frank`/`Raccord PVC ciment`, Swisspor (sous-familles = gammes avec photos propres ; `Étanchéité liquide` et `Toitures végétalisées`
restent des familles), Caniveau (sous-familles = gammes ACO avec niveau 3), ALZO (DN en sous-familles, tri numérique dédié), CreaBeton (21 sous-familles). Le nom de famille/sous-famille est une clé : `HGC_SUB_ORDERS`, `HGC_CONFIG`, `NO_DIAMETER_SPLIT_INDUNI`,
`SOREVAL_MODE_BY_SOUS` (transport Soreval, lit maintenant `sousSousFamille` Recyclé/Classé), règles « +1 », `i18n_dict_categories.js`. Le seed (`upsert_all`, à chaque
démarrage) propage les nouveaux noms en base.

## Deploy workflow (always follow this exact sequence)

**Déploiement automatique** : une fois les vérifications faites, déployer sur `main` sans attendre de « pousse »/« déploie » du propriétaire — sauf si une validation de sa part est nécessaire (choix ambigu, action risquée ou irréversible, données à confirmer).

1. Edit, then run the full test suite: `bin/rails test` (must be 0
   failures/errors before committing).
2. For any `public/catalogue.html` change, also run the JS syntax-check
   snippet above, and prefer a quick Playwright smoke test for anything
   UI/flow-related (log in as a throwaway seeded user, drive the page,
   screenshot, clean up the seeded data afterward).
3. `git add -A && git commit` with a descriptive French message.
4. `git push -u origin claude/reprise-eshop-induni-2klf95`.
5. `git fetch origin main && git merge-base --is-ancestor origin/main HEAD`
   — if this fails, someone pushed to `main` independently (has happened via
   direct GitHub-web uploads); merge `origin/main` into the branch first,
   don't force-push.
6. `git push origin claude/reprise-eshop-induni-2klf95:main` — Railway
   auto-deploys from `main`. Any new migration runs automatically on
   deploy, but always run `bin/rails db:migrate` locally first to verify it
   applies cleanly.

## Local verification pattern

`bin/rails server -p 3099 -e development -d` to start a background dev
server; seed one-off test users/data via a scratch `.rb` file passed to
`bin/rails runner <file>` (embedding multi-line Ruby directly in a bash `-e`
string reliably fails with cryptic Bundler errors — always use a file);
drive with a Python Playwright script
(`executable_path='/opt/pw-browsers/chromium'`); screenshot and read via the
Read tool; then clean up seeded users/products/orders and
`pkill -f "puma 8.0.2.*ESHOP-INDUNI"` before finishing.

## Import de devis en EUR/USD (production)

`DevisExtractorService` renvoie aussi `currency` (CHF/EUR/USD, lue sur le PDF : « TOTAL EUR », €, TVA FR…) ; `/api/devis_imports`
la transmet. Dans `catalogue.html` (`devisCurrency`, `devisRate()`), l'écran d'import affiche et plafonne les prix dans la devise du
devis, puis `addDevisItemsToCart` stocke en CHF (calcul interne, prix × cours) et passe le panier dans cette devise
(`setCartCurrency`) : les montants affichés sont ceux du devis. Prix confidentiels : CHF forcé.

## Photos HILTI (hilti.ch, environnement test)

161 articles HILTI ont une photo (`/images/products/hilti-ch-<fichier hilti.ch>.jpg`, 600 px, 56 fichiers : les variantes d'une même
famille partagent la photo). Source : recherche `https://www.hilti.ch/fr/search?text=<n° article>` ; la photo n'est retenue que si le
résultat porte exactement `itemCode=<n° article>` (les articles « remplacés par » un autre n° sont laissés sans photo : 4 articles).
Visibles seulement en mode Développement : `Api::ProductsController#visible_image` masque `/images/products/hilti-ch-*` hors dev_mode
(les photos HILTI fournies à la main `hilti-<n°>.jpg` restent publiques ; les nouvelles sont nommées `hilti-ch-*`). Pour ouvrir à tous : retirer ce masquage. Photos propriété de Hilti, usage interne.

## HGC : sous-famille « Liteau » (Coffrage & Étaiement)

Famille HGC `Coffrage & Étaiement` › sous-famille `Liteau` (déclarée dans la carte de famille et `HGC_SUB_ORDERS` de `catalogue.html`, dictionnaire de langues) :
`Profils triangulaires` (3 profils plastique creux 10/15/20 mm au lot de 100 m, déplacés depuis « Profils plastique », + 5 Constri 10 à 30 mm au paquet de 100 ou 50 m, art. 100012205…100012253)
et `Chanfreins` (5 TAM Chanfrein/PNR avec onglet 10 à 30 mm, L250 cm, prix à la pièce, art. 100139571…100139575). Prix nets d'après les captures du site HGC (prix barrés non repris).

## Chartes graphiques (environnement test « Développement » uniquement)

**Chartes restantes (6)** : Charte INDUNI officielle, Chantier, Terrain, Béton & Hazard, Béton & Hazard · bandeau INDUNI, Panneau routier. Supprimées à la demande du propriétaire : Induni Bleu, Bleu ciel doux, Verre, Aurore, Pop Chantier (les anciennes descriptions ci-dessous sont historiques).

**EN PRODUCTION (17.12.2026) : seule la Charte INDUNI officielle est appliquée à tous les utilisateurs** (`thmProdInit()` : feuille `css('induni')` + `TOPBAR_CSS`, `data-thm="induni"`, ni bouton 🎨 ni autre charte ; le sélecteur complet reste réservé à `perms.dev_mode`). Pour la retirer : supprimer l'appel `thmProdInit`.

**Charte INDUNI officielle** (`k:'induni'`, première de la liste `THEMES`, rubrique « Charte INDUNI » du sélecteur) : palette et police lues dans le modèle `public/templates/modele_induni.pptx` (bleu #0039A6, bleus clairs #8AB1DD / #CBDAEC / #E7ECF4, gris #C6C6C5 / #656565, fond blanc, Avenir Next LT Pro), angles peu arrondis, sans ombres.

**Béton & Hazard · bandeau INDUNI** (`k:'beton2'`, juste après `beton`) : même charte que Béton & Hazard mais seul le bandeau du haut passe en bleu INDUNI #0039A6 (boutons du bandeau blancs).

Bouton flottant « 🎨 Charte graphique 🧪 » (bas-droite, `thmInit()`, appelé avec `amzInit()` seulement si `perms.dev_mode`, dernier `<script>` de
`catalogue.html`, préfixe `thm*`) : 5 habillages (Induni Bleu, Blanc épuré, Bleu ciel doux, Éditorial noir & blanc, Chantier) + « Actuelle ». Un attribut
`data-thm` sur `<html>` et des variables CSS `--t-*` (liste `THEMES`, feuille injectée `#thmStyle`) surchargent topbar, boutons, cartes, bandeaux, tiroir/fenêtres
et la vue Amazon (`amz*`) ; aucun HTML modifié, choix mémorisé (`localStorage.eshopTheme`), jamais appliqué hors dev_mode. Palette marque : bleu Induni #0039A6
(modèle PowerPoint). Série 2 « plus modernes » : Verre (translucide), Nuit (sombre), Menthe, Néo-brutaliste, Aurore (dégradé) ; une charte peut porter du CSS propre (`x`, `@` = préfixe `html[data-thm=…]`, ajouté APRÈS les règles communes). Nuit : surveiller les textes à couleur codée en dur (modales/tiroir restent clairs). Nouvelle charte = une entrée dans `THEMES`. Pour ouvrir à tous : retirer le garde `perms.dev_mode`.

## Chartes « série 3 » et Vue Chantier (environnement test « Développement » uniquement)

**Série 3 « pensées pour le chantier »** (même sélecteur 🎨, `THEMES` de `catalogue.html`) : Terrain (orange sécurité, gros boutons, lisible au soleil), Béton & Hazard (gris béton, bande
jaune/noir), Panneau routier (cadre bleu épais, bouton rouge), Pop Chantier (tuiles colorées, boutons verts), Hi-Vis Nuit (anthracite + vert fluo).
**Vue Chantier** : bouton « 🦺 Vue Chantier 🧪 » (`chvInit()`, dernier `<script>`, préfixe `chv*`, `state.view === 'chv'` branché dans `render()` seulement si `perms.dev_mode`),
écran mobile d'abord pour un chef de chantier, minimum de clics : chantier du jour déjà choisi (`getChantierChoice`, changeable en tapant), « Mes habituels » = articles les plus commandés
sur ce chantier (`getOrderHistory`, repli sur toutes les commandes visibles) ajoutables en **1 clic à la quantité de la dernière commande**, « Recommander » une commande entière en 1 clic
(`chvReorder`, mesuré comme `reprise`), grand champ de recherche (recopié dans `#searchBox`, donc mesuré par l'agent d'usage, moteur `scoreProductV49`), rayons en grosses tuiles, barre
« Commander → » toujours visible (`chvCheckout` : ferme la suggestion « +1 », ouvre le bon de commande avec le chantier déjà rempli), puces de date de livraison (3 prochains jours ouvrés + Urgent,
`dateChips`, ajoutées au bon de commande en mode Développement). Aucun prix confidentiel (`priceHtml`). Pour ouvrir à tous : retirer les gardes `perms.dev_mode`.
Note : les données réelles de l'agent d'usage (production) n'étaient pas lisibles depuis l'environnement de développement ; la vue s'appuie sur ses mesures documentées (recherche par la barre,
reprise de commande, mots tapés) — à confirmer sur les chiffres réels (Admin > Agent d'usage).

## Chartes réduites et « Mes applications » (environnement test « Développement » uniquement)

Chartes supprimées (Néo-brutaliste, Nuit, Menthe, Blanc épuré, Éditorial, Hi-Vis) : il en reste 10 ; **Pop Chantier** recolorié (orange / turquoise / sable au lieu d'indigo / vert).
La vue « Mammut » a été supprimée à la demande du propriétaire.
**Accueil** : bandeau « Mes applications 🧪 » PIXID / M-Files / ABACUS (tuiles ludiques, **aucun lien** : toast « accès bientôt disponible » ; pastilles
génériques, pas les logos officiels). **Barre du haut** (feuille `#thmTopbarStyle` de `thmInit`) : boutons homogènes, logo 80 px, défilement horizontal sur mobile.

## Vues Business et McMaster, sélection multi-chantier (environnement test « Développement » uniquement)

**Vue Business** (`abzInit()`, `state.view === 'abz'`, `renderAbz`, préfixe `abz*`, même bloc que la vue Amazon) : façon Amazon Business — « Commande rapide » (lignes `n° article ; quantité`
→ sélection multi-fournisseurs, chantier courant), « Acheter à nouveau » (`chvReorder` sur les dernières commandes), tableau dense avec « Ajouter au panier » et « ＋ Sélection »,
équivalents moins chers. **Vue McMaster** (`mcmInit()`, `state.view === 'mcm'`, `renderMcm`, préfixe `mcm*`) : façon mcmaster.com — arborescence Famille › Sous-famille avec compteurs à gauche,
tableau de spécifications, quantité + Entrée = ajout au panier, aucune animation. Aucun prix confidentiel affiché.
**Sélection multi-fournisseurs MULTI-CHANTIER** : chaque ligne de `SMART_SEL` porte `ch` (chantier de livraison, défaut = chantier courant `smartRealChantierNom()`, lecture `smartEntryCh`).
Onglets « 📍 chantier (n) » dans la fenêtre, liste de chantier par ligne (`smartRowMove`), « ＋ Même sélection pour un autre chantier… » (`smartCopyTo`). Le plan, les dates, les fournisseurs
imposés, l'enlèvement et les zones Canplast/Soreval sont propres à chaque chantier (`smartSwitchCh`, `SMART_CH_STATE`) ; `smartChantierNom()` = chantier affiché (`SMART_ACTIVE_CH`).
Envoi = une commande par fournisseur POUR LE CHANTIER AFFICHÉ (les autres chantiers restent dans la sélection ; changer d'onglet pour les envoyer). Pas encore d'envoi « tous chantiers » en un clic.
