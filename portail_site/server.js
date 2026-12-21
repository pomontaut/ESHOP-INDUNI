// Portail achat Induni : serveur sans dépendance. Les adresses des briques viennent des
// variables d'environnement (une brique sans adresse s'affiche « à venir »).
const http = require("http"), fs = require("fs"), path = require("path");
const E = process.env;
const BRIQUES = [
  { key: "eshop", icone: "🛒", label: "E-shop", description: "Catalogues fournisseurs et commandes.", url: E.ESHOP_URL },
  { key: "soumission", icone: "📄", label: "Soumission", description: "Demandes de prix et suivi des offres par lot.", url: E.SOUMISSION_URL },
  { key: "evaluation", icone: "⭐", label: "Évaluation fournisseur", description: "Notation et suivi de la performance des fournisseurs.", url: E.EVALUATION_URL },
  { key: "contratheque", icone: "📑", label: "Contrathèque", description: "Contrats et accords cadre.", url: E.CONTRATHEQUE_URL },
  { key: "spend", icone: "📊", label: "Spend analyse", description: "Analyse des dépenses d'achat.", url: E.SPEND_URL },
  { key: "base_fournisseurs", icone: "🏭", label: "Base fournisseurs", description: "Référentiel des fournisseurs.", url: E.BASE_FOURNISSEURS_URL },
  { key: "indicateurs", icone: "📈", label: "Indicateurs achats", description: "Tableaux de bord et KPI achats.", url: E.INDICATEURS_URL },
  { key: "agent_tco", icone: "🤖", label: "Agent TCO", description: "Agent support pour l'élaboration de TCO.", url: E.AGENT_TCO_URL },
  { key: "bibliotheque_prix", icone: "💰", label: "Bibliothèque de prix", description: "Prix de référence par article.", url: E.BIBLIOTHEQUE_PRIX_URL },
].map(b => ({ ...b, url: (b.url || "").trim() || null }));

http.createServer((req, res) => {
  const p = req.url.split("?")[0];
  if (p === "/up") { res.end("ok"); return; }
  if (p === "/briques.json") {
    res.writeHead(200, { "Content-Type": "application/json", "Cache-Control": "no-store" });
    res.end(JSON.stringify(BRIQUES)); return;
  }
  res.writeHead(200, { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" });
  fs.createReadStream(path.join(__dirname, "index.html")).pipe(res);
}).listen(process.env.PORT || 3000, "0.0.0.0");
