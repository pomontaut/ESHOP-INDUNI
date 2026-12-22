namespace :catalog do
  # The real catalog/chantiers data is only ever created inside data-migration
  # `up` methods. That's fragile: on a fresh/empty database Rails' db:migrate
  # takes a "load db/schema.rb + stamp schema_migrations" shortcut instead of
  # replaying every migration's `up`, which silently skips all that seeding
  # (schema.rb only ever contains structure, never data). This task
  # idempotently (re)creates the essential reference data — suppliers,
  # catalog products, chantiers — so it can be run unconditionally on every
  # boot as a safety net, regardless of how the schema got there.
  desc "Idempotently (re)seed suppliers, catalog products and chantiers from db/seed_data"
  task seed: :environment do
    required_suppliers = {
      "HG COMMERCIALE" => {
        email: "yannick.mace@hgc.ch", phone: "0041 22 343 85 50", fax: "0041 22 343 40 92",
        address: "Stauffacherquai 46", postal_code: "8022", city: "Zürich", country_code: "CH",
        supplier_number: "230977", ide_number: "CHE-105.836.561", payment_condition: "30 jours 2%"
      },
      "Canplast" => {
        email: "commandes@canplast.ch", phone: "0041 21 637 37 77", fax: "0041 21 637 37 78",
        address: "Route de Sollens 2B", postal_code: "1029", city: "Villars-Ste-Croix", country_code: "CH",
        supplier_number: "883849", ide_number: "CHE-106.016.827", payment_condition: "30 jours 5%"
      },
      "Leuba HIAG" => {
        email: "william.bouquet@leubahiag.ch", phone: "0041 58 470 66 66",
        address: "Planchettes 1", postal_code: "1032", city: "Romanel-s-Lausanne", country_code: "CH",
        supplier_number: "100123867", ide_number: "CHE-100.123.867", payment_condition: "30 jours 2%"
      },
      "CreaBeton" => {
        email: "commandes@creabeton.ch", phone: "0848 400 401",
        address: "Bohler 5", postal_code: "6221", city: "Rickenbach LU", country_code: "CH",
        supplier_number: "11947"
      },
      "MBT" => {
        email: "didier.hossmann@mbt-bautechnik.com"
      },
      "ALZO AG" => {
        email: "info@alzo.ch", phone: "041 500 50 16", fax: "041 500 50 17",
        address: "12 Unterleh", postal_code: "6300", city: "Zug", country_code: "CH"
      },
      "Soreval" => {
        email: "l.sogno@soreval.ch", phone: "+41 22 341 15 71",
        address: "10, Route de la Maison Carrée", postal_code: "1242", city: "Satigny", country_code: "CH"
      },
      # Coordonnées de commande non communiquées dans l'accord tarifaire fourni :
      # à compléter par un admin (fiche fournisseur) avant le premier envoi réel.
      "BTest" => {},
      "LCBE" => {
        email: "info@lcbe.ch", phone: "021 947 47 58",
        address: "Route de l'Industrie 43B", postal_code: "1615", city: "Bossonnens", country_code: "CH"
      },
      # Conditions 2026 (offre 00453640 du 05.12.2025), prix nets confidentiels
      # (chaque page de l'offre est marquée CONFIDENTIAL) : voir
      # Supplier#confidential_pricing, qui masque ces prix partout sauf dans
      # l'Analyse achat.
      "Sika" => {
        email: "brugger.patrick@ch.sika.com", phone: "+41 79 847 23 85",
        address: "Tüffenwies 16", postal_code: "8048", city: "Zürich", country_code: "CH",
        ide_number: "CHE-116.323.165", payment_condition: "30 jours net",
        confidential_pricing: true
      },
      # Devis 202600001 du 07.01.2026 (V/Référence Emilie Baranski).
      "GANAMAT SA" => {
        email: "info@ganamat.ch", phone: "+41 22 341 04 61", fax: "+41 22 341 20 65",
        address: "Chemin des Batailles 16", postal_code: "1214", city: "Vernier", country_code: "CH",
        ide_number: "CHE-113.699.912", payment_condition: "30 jours net"
      },
      # Liste de prix nets swisspor Romandie SA, valable dès le 22.06.2026
      # (No. Client 102061). Contact conseil/vente : Mickaël Scalisi,
      # +41 21 948 48 80, mickael.scalisi@swisspor.com — adresse de commande
      # ci-dessous (rue non communiquée sur le document fourni).
      "Swisspor" => {
        email: "commandes@swisspor.com", phone: "+41 21 948 48 80",
        postal_code: "1618", city: "Châtel-St-Denis", country_code: "CH"
      },
      # Catalogue Max Frank AG 2026 (prix nets, colonne « Netto Preis »). Adresse reprise du
      # document ; e-mail de commande NON communiqué : à saisir dans Admin > Fournisseurs
      # avant tout envoi (sans adresse, l'envoi échoue « Missing to field »).
      "Max Frank" => {
        phone: "+41 31 740 55 55", address: "Industriestrasse 100", postal_code: "3178", city: "Bösingen", country_code: "CH"
      },
      # Albanese Baumaterialien AG (Winterthur) : conditions d'achat INDUNI & CIE SA 2026-2027
      # (valables jusqu'au 30.06.2027, paiement 30 jours net). Adresse e-mail du pied de page du
      # document (info@albanese.ch) : à remplacer par l'adresse de commande dans Admin > Fournisseurs
      # si Albanese en communique une autre.
      "Albanese" => {
        email: "info@albanese.ch", phone: "+41 52 213 86 41", fax: "+41 52 213 73 59",
        address: "Maienriedweg 1a", postal_code: "8408", city: "Winterthur", country_code: "CH",
        ide_number: "CHE-116.361.800", payment_condition: "30 jours net"
      },
      # Décision Achats : toute commande passée depuis le Dépôt INDUNI (EFCO,
      # HILTI, Matériel Induni) part systématiquement à magasin@induni.ch,
      # jamais directement au fournisseur externe — voir la correction
      # explicite ci-dessous (ne s'applique qu'aux nouveaux enregistrements).
      "EFCO" => { email: "magasin@induni.ch" },
      # Extrait de l'accord-cadre HILTI (onglet "BC Standard" du catalogue
      # BC Induni), prix nets déjà calculés (Bruttopreis - Rabatt %) : forets,
      # burins, disques et lames couramment commandés.
      "HILTI" => { email: "magasin@induni.ch" },
      # Export ABACUS du dépôt Induni (997 articles, tous Type_categorie
      # "Vente" / dépôt 230) : matériel et équipement propre à Induni
      # (échelles, EPI, outillage, signalisation...), pas un fournisseur
      # externe — c'est un transfert interne depuis le dépôt.
      "Matériel Induni" => { email: "magasin@induni.ch" },
      # Aspiratrice / pompage / transport de déchets liquides. En test
      # uniquement (Supplier::TEST_ONLY_NAMES) et restreints à un canton
      # (visible_cantons) : Tinguely = Vaud, SGTT = Genève. E-mail de commande
      # non communiqué : à compléter par un admin (Admin > Fournisseurs).
      "Tinguely" => { visible_cantons: [ "VAUD" ] },
      "SGTT" => { visible_cantons: [ "GENEVE" ] }
    }.freeze

    # "Alzo" (mauvaise casse/nom, remplacé par "ALZO AG") a été seedé par
    # erreur : on le supprime à chaque boot pour ne jamais le laisser réapparaître.
    Supplier.where(name: "Alzo").find_each do |supplier|
      supplier.products.delete_all
      supplier.destroy
    end

    # « HGC » et « HG COMMERCIALE » étaient deux fiches pour le même
    # fournisseur (suppliers:import renomme par numéro, ce seed recréait
    # « HGC » par nom) : fusion idempotente avant de (re)créer quoi que ce soit.
    SupplierMerger.merge!(target_name: "HG COMMERCIALE", source_names: [ "HGC" ])

    # N'initialise les coordonnées que pour un fournisseur réellement nouveau :
    # sinon on écraserait à chaque redémarrage les modifications faites depuis
    # l'admin (email, adresse, etc.).
    required_suppliers.each do |name, attrs|
      supplier = Supplier.find_or_initialize_by(name: name)
      supplier.update!(attrs) if supplier.new_record?
    end

    # Correction ponctuelle : l'ancienne adresse de commande CreaBeton
    # (info@creabeton.ch) a été saisie avant que le bon contact ne soit connu.
    # On ne la corrige que si elle vaut encore exactement l'ancienne valeur,
    # pour ne jamais écraser une adresse modifiée depuis l'admin.
    Supplier.where(name: "CreaBeton", email: "info@creabeton.ch")
            .update_all(email: "commandes@creabeton.ch")

    # Correction ponctuelle : l'adresse de commande Soreval n'était pas connue
    # au moment de la création du fournisseur (seedé sans e-mail). On ne la
    # complète que si elle est encore vide, pour ne jamais écraser une
    # modification faite depuis l'admin.
    Supplier.where(name: "Soreval", email: [ nil, "" ])
            .update_all(email: "l.sogno@soreval.ch", phone: "+41 22 341 15 71",
                         address: "10, Route de la Maison Carrée", postal_code: "1242", city: "Satigny", country_code: "CH")

    # Correction ponctuelle : l'adresse de commande Swisspor n'était pas connue
    # au moment de la création du fournisseur. On ne la complète que si elle
    # est encore vide, pour ne jamais écraser une modification faite depuis
    # l'admin.
    Supplier.where(name: "Swisspor", email: [ nil, "" ])
            .update_all(email: "commandes@swisspor.com", phone: "+41 21 948 48 80",
                         postal_code: "1618", city: "Châtel-St-Denis", country_code: "CH")

    # Correction critique : un fournisseur "Sika" a pu être auto-créé sans
    # confidential_pricing (ex. via Api::OrdersController#create's
    # find_or_create_by!, si une commande a été passée avant que ce seed ne
    # tourne) — dans ce cas `new_record?` est déjà faux ci-dessus et
    # confidential_pricing reste à son défaut `false` pour toujours, ce qui a
    # fait fuiter le prix net Sika sur de vrais bons de commande. Contrairement
    # aux corrections d'adresse ci-dessus, aucune valeur "false" n'est ici une
    # personnalisation admin légitime à préserver : Sika doit toujours être
    # confidentiel.
    Supplier.where(name: "Sika", confidential_pricing: false).update_all(confidential_pricing: true)

    # Famille « GEOTEXTILE » renommée « Géotextiles » (structure commune, étape 2) : les articles
    # hors JSON (ajoutés via un devis, ou déjà commandés donc non purgés) gardaient l'ancien nom
    # et formaient une carte « GEOTEXTILE » séparée. On les range avec les autres, dans « Géotextile non tissés ».
    Product.where(famille: "GEOTEXTILE").update_all(famille: "Géotextiles", sous_famille: "Géotextile non tissés")

    # Les 3 catalogues du Dépôt INDUNI (EFCO, HILTI, Matériel Induni) ont pu
    # être auto-créés sans e-mail avant que ce seed ne tourne — contrairement
    # à Sika ci-dessus, on ne force magasin@induni.ch que si l'e-mail est
    # encore vide, pour ne jamais écraser une adresse qu'un admin aurait
    # déjà personnalisée depuis (Admin > Fournisseurs).
    Supplier.where(name: [ "EFCO", "HILTI", "Matériel Induni" ], email: [ nil, "" ])
            .update_all(email: "magasin@induni.ch")

    catalog_path = Rails.root.join("db/seed_data/catalog_products.json")
    if File.exist?(catalog_path)
      supplier_ids = Supplier.where(name: required_suppliers.keys).pluck(:name, :id).to_h
      items = JSON.parse(File.read(catalog_path)).select { |it| supplier_ids.key?(it["catalog"]) }
      now = Time.current

      rows = items.map do |it|
        {
          supplier_id:       supplier_ids[it["catalog"]],
          reference:         it["article"],
          name:              it["designation"],
          unit_price:        it["prix"],
          descriptif:        it["descriptif"],
          unite:             it["unite"],
          famille:           it["famille"],
          sous_famille:      it["sousFamille"],
          sous_sous_famille: it["sousSousFamille"],
          icone:             it["icone"],
          image:             it["image"],
          fiche_url:         it["ficheUrl"],
          equivalence_key:   it["equivalenceKey"].presence,
          qte_palette:       it["qtePalette"],
          stock_status:      it["stockStatus"],
          poids_kg:          it["poids"],
          prix_m2:           it["prixM2"],
          prix_externe:      it["prixExterne"],
          manually_added:    false,
          created_at:        now,
          updated_at:        now
        }
      end.uniq { |r| [ r[:supplier_id], r[:reference] ] }

      # Historique des prix (Admin > Produits > export Excel) : le upsert en
      # masse contourne les callbacks de Product, on compare donc avant/après.
      # Un prix inchangé n'ajoute jamais de ligne.
      prices_before = Product.pluck(:supplier_id, :reference, :unit_price).to_h { |sid, ref, price| [ [ sid, ref ], price ] }

      rows.each_slice(500) do |slice|
        Product.upsert_all(slice, unique_by: :index_products_on_supplier_id_and_reference)
      end

      ProductPriceChange.record_seed_changes(prices_before)

      # HG COMMERCIALE and Leuba HIAG sheets cover ~99% of the known catalog: treat them
      # as a full refresh (items missing from the current JSON are discontinued).
      # Products confirmed live from a devis import (manually_added: true)
      # aren't part of the JSON and are excluded from this cleanup, or every
      # deploy would silently wipe them out. A discontinued product referenced
      # by a past order is kept too (deleting it would violate the order_lines
      # foreign key and abort every subsequent boot, as happened in production).
      [ "HG COMMERCIALE", "Leuba HIAG" ].each do |catalog|
        supplier_id = supplier_ids[catalog]
        next unless supplier_id

        current_refs = items.select { |it| it["catalog"] == catalog }.map { |it| it["article"] }.to_set
        Product.where(supplier_id: supplier_id, manually_added: false)
               .where.not(reference: current_refs.to_a)
               .where.not(id: OrderLine.select(:product_id))
               .delete_all
      end
    end

    # Chantiers are now managed by admins through /admin/chantiers, so this is
    # a one-time bootstrap (and a recovery net if the table is ever found
    # empty, e.g. after a schema-only DB reset) rather than a full refresh:
    # re-running it unconditionally would wipe out every admin edit on each
    # container boot.
    chantiers_path = Rails.root.join("db/seed_data/chantiers.json")
    if File.exist?(chantiers_path) && Chantier.count.zero?
      now = Time.current
      rows = JSON.parse(File.read(chantiers_path)).map do |it|
        it.slice(
          "nom", "contraintes_acces", "adresse", "npa", "ville", "carte_interactive",
          "technicien", "natel_technicien", "email_technicien",
          "contremaitre", "natel_contremaitre", "email_contremaitre",
          "chef_equipe", "natel_chef_equipe", "email_chef_equipe", "consortium"
        ).merge("created_at" => now, "updated_at" => now)
      end

      rows.each_slice(500) { |slice| Chantier.insert_all(slice) }
    end

    NomenclatureEntry.seed_from_json! if NomenclatureEntry.table_exists?

    puts "catalog:seed — #{Supplier.count} fournisseurs, #{Product.count} produits, #{Chantier.count} chantiers"
  end
end
