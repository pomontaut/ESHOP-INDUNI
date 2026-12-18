# Aide d'utilisation de l'e-shop Induni (base de connaissances de l'assistant)

## Principe général
L'e-shop sert à commander du matériel de construction chez les fournisseurs d'Induni & Cie SA. On choisit un chantier,
on cherche des articles, on remplit un panier (UN SEUL fournisseur par panier), on génère le bon de commande (PDF) et
on l'envoie au fournisseur par e-mail depuis l'application. Les prix affichés sont les prix nets d'Induni.

## Choisir son chantier
À l'ouverture, on choisit le chantier (n° ou nom). Un utilisateur ne voit que les chantiers où il est technicien,
contremaître ou chef d'équipe (ou ceux de son secteur, ou ceux qu'un administrateur lui a attribués). Chantier absent de la
liste : demander à un administrateur de contrôler la fiche chantier (e-mail) ou l'attribution.

## Trouver un article
- Barre de recherche en haut : taper des mots de la désignation, une dimension (ex. « 110 »), une référence ou un n° INDUNI.
  Les accents et les majuscules ne comptent pas. On peut aussi taper un mot courant (« culotte », « clapet anti-retour »).
- « Recherche guidée » : menus déroulants catalogue › famille › sous-famille.
- Navigation par cartes : accueil › fournisseur › famille › sous-famille.
- La flèche « retour » du navigateur revient à l'écran précédent.
- Rien trouvé : essayer moins de mots, un autre mot, ou la recherche guidée ; sinon signaler la recherche au support.

## Fiche article
Photo (quand elle existe), désignation, référence fournisseur, n° INDUNI, prix net, unité (pièce, mètre, paquet, m², m³…),
poids indicatif, lien « Fiche article » du fournisseur. Pour HG COMMERCIALE : bouton « Stock HGC » (information indicative,
ne bloque jamais la commande). Les équivalents d'autres fournisseurs sont proposés quand ils existent (même unité seulement).
Certains fournisseurs ont des prix confidentiels (accords cadre) : le prix n'est pas affiché et le bon de commande
indique « Conformément à nos accords cadre » — c'est normal.

## Panier
- Bouton « Ajouter » sur la fiche, quantité modifiable avec − / + ou en tapant.
- Un panier = un seul fournisseur. Ajouter un article d'un autre fournisseur demande de vider le panier.
- Sous le panier : sous-total, poids indicatif (repère de remplissage d'un camion), transport, total.
- Des suggestions « article + 1 » (accessoires associés) peuvent apparaître : rien n'est ajouté sans clic.
- Devise : liste « Devise » (CHF par défaut, EUR ou USD en indicatif ; CHF forcé pour les prix confidentiels).
- « Article générique » (tuile « ＋ Article générique » dans les listes) : réservé aux conducteurs de travaux, contremaîtres,
  chefs d'équipe et administrateurs, pour un article absent du catalogue.

## Transport / livraison
Les frais de transport sont calculés automatiquement selon le fournisseur (forfaits, zone, seuils, surcharge carburant,
RPLP…) et ajoutés au total ; ils figurent aussi sur le bon de commande. Pour Canplast et Soreval, la commune/NPA de
livraison détermine la zone. Un doute sur un montant de transport : le signaler au support avec le fournisseur et le panier.

## Enlèvement au dépôt (HG COMMERCIALE, Matériel Induni)
Case « Enlèvement dépôt » dans le panier : plus de frais de livraison, et le bon de commande indique « Enlèvement au dépôt par
Induni » avec la date d'enlèvement souhaitée. En version test, une estimation « Trajet estimatif : xx min » (aller + 15 min de
chargement + retour) s'affiche ; sans trafic en direct c'est une estimation.

## Générer et envoyer le bon de commande
Bouton « Générer le bon de commande » : formulaire (n° de chantier, date de livraison ou d'enlèvement, contact et téléphone de
réception, conducteur de travaux, remarques, adresse e-mail du fournisseur). Le contact de réception propose les personnes du
chantier ; saisie libre possible. Le PDF est envoyé au fournisseur (le technicien du chantier est en copie). Un numéro
ESHOP_INDUNI_nn est attribué. Prévisualisation possible avant l'envoi.
Si le montant dépasse le seuil d'approbation du fournisseur, la commande part en validation : le conducteur de travaux reçoit
un e-mail avec les liens Approuver / Refuser ; le fournisseur n'est prévenu qu'après approbation.

## Suivi des commandes (Dashboard)
Le Dashboard liste les commandes des chantiers visibles de l'utilisateur, avec une barre de recherche (n°, fournisseur,
chantier, auteur, référence, nom d'article). Actions : voir le détail, relancer le fournisseur, annuler (le fournisseur est
prévenu), « Envoyer à… » (copie à une autre adresse). Seuls les administrateurs peuvent supprimer une commande.
Le trombone 📎 en début de ligne ouvre le bon de commande PDF de la commande (même document que celui envoyé au fournisseur). Le fichier PDF est nommé « commande_<n° de commande>_<chantier>_<fournisseur>.pdf », y compris en pièce jointe de l'e-mail.

## Langues
Drapeaux FR / EN / ES / IT / PT à droite de la barre de recherche. Les noms d'articles, le bon de commande et les e-mails
restent en français.

## Import d'un devis
« Import de devis » : lire un devis PDF fournisseur et remplir le panier (devises CHF/EUR/USD reconnues).

## Problèmes fréquents (assistance technique)
- Page qui ne se met pas à jour, catalogue vide ou ancien : recharger sans cache (Ctrl+F5), ou ouvrir en navigation privée.
  Edge peut conserver d'anciennes données.
- Un fournisseur/catalogue n'apparaît pas : l'accès aux catalogues est réglé par un administrateur (Admin > Utilisateurs) ;
  certains catalogues sont réservés à un canton (ex. Tinguely = Vaud, SGTT = Genève).
- Chantier absent : voir « Choisir son chantier ».
- E-mail de commande non reçu par le fournisseur : vérifier l'adresse dans le champ « À » ; contrôler le Dashboard (statut) ;
  en environnement test, aucun e-mail ne part au fournisseur (tout est redirigé vers le support).
- Message « Aucune adresse e-mail de commande » : l'adresse du fournisseur manque, un administrateur doit la saisir
  (Admin > Fournisseurs).
- Zone Canplast/Soreval « non déterminée » : saisir la commune de livraison dans le panier.
- Mot de passe ou connexion : demander une réinitialisation à un administrateur.
- Erreur affichée / comportement bizarre : noter l'écran, ce qui a été cliqué et le message, puis contacter le support.

## Ce que l'assistant ne fait pas
Il n'a pas accès aux prix confidentiels, ni aux commandes d'un utilisateur, et ne peut ni passer, ni modifier, ni annuler une
commande. Pour tout cela, utiliser l'e-shop ou contacter le support / un administrateur.

## Vue Chantier (version test)
Dans l'environnement test « Développement », le bouton « 🦺 Vue Chantier » ouvre un écran simplifié pour le chef de chantier : le chantier du jour est déjà
choisi, les articles habituels du chantier s'ajoutent en un clic (avec la quantité de la dernière commande), une commande précédente peut être recommandée
en un clic, puis « Commander » ouvre le bon de commande avec le chantier rempli et des boutons de date de livraison (demain, jours suivants, urgent).
Le bouton « 🎨 Charte graphique » (version test) change l'habillage de l'e-shop.

## Assistant vocal (version test)
Dans l'environnement test « Développement », le bouton « 🎙️ Assistant vocal » (en bas à gauche) permet de piloter l'e-shop à la voix (Chrome ou Edge ; les consignes
peuvent aussi être écrites dans le champ). Valable pour tous les catalogues. Exemple : « cherche tuyau pvc 125 », « prends la référence Canplast » (ou « prends le 2 »),
« ajoute au panier », « mets 30 m », « code postal 1227 » (zone Canplast), « option grue » (ou « sans grue », « enlèvement »), « valide le panier ». Plusieurs consignes peuvent
être dites d'une traite. Si plusieurs résultats correspondent, l'assistant demande lequel ; si le panier contient un autre fournisseur, il demande « oui » pour le vider.
« Valider le panier » ouvre seulement le bon de commande : l'envoi au fournisseur se fait toujours par un clic de l'utilisateur, jamais à la voix.
