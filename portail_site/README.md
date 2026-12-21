# Portail achat (site séparé)

Service Railway indépendant : page d'accueil qui renvoie vers chaque brique.
Dans Railway : nouveau service depuis ce dépôt, **Root Directory = `portail_site`**.

Variables d'environnement (une brique sans adresse = « à venir ») :
`ESHOP_URL`, `SOUMISSION_URL`, `BASE_FOURNISSEURS_URL`, `EVALUATION_URL`,
`CONTRATHEQUE_URL`, `SPEND_URL`, `INDICATEURS_URL`, `BIBLIOTHEQUE_PRIX_URL`, `AGENT_TCO_URL`.

Local : `ESHOP_URL=https://… node server.js` puis http://localhost:3000
