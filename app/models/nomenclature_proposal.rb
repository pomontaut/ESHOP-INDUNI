# Proposition de l'agent « Nomenclature articles INDUNI » pour UN article fournisseur : classement ABACUS
# (n° compta, famille › sous-famille › catégorie › libellé), désignation INDUNI et équivalences, à valider
# (ou corriger) par un administrateur. À la validation → NomenclatureEntry (source « agent »).
class NomenclatureProposal < ApplicationRecord
  HGC_SEED = Rails.root.join("db/seed_data/nomenclature_proposals_hgc.json")
  MATCHES = %w[exacte proche hors_base].freeze

  validates :supplier_name, :supplier_reference, presence: true
  validates :abacus_match, inclusion: { in: MATCHES }
  validates :status, inclusion: { in: %w[pending validated] }

  scope :pending, -> { where(status: "pending") }

  # Équivalences libres de l'administrateur : [[fournisseur, référence], …]
  def manual_link_list = parse_links(manual_links)
  def excluded_link_list = parse_links(excluded_links)

  def add_link(supplier, reference)
    self.manual_links = (manual_link_list | [ [ supplier, reference ] ]).to_json
    self.excluded_links = (excluded_link_list - [ [ supplier, reference ] ]).to_json
  end

  def remove_link(supplier, reference)
    self.manual_links = (manual_link_list - [ [ supplier, reference ] ]).to_json
    self.excluded_links = (excluded_link_list | [ [ supplier, reference ] ]).to_json
  end

  def parse_links(json)
    json.present? ? JSON.parse(json) : []
  rescue JSON::ParserError
    []
  end
  private :parse_links

  # Catalogues (fournisseurs) pas encore entièrement traités : produits sans ligne de nomenclature.
  def self.catalogs_to_process
    done = NomenclatureEntry.group(:supplier_name).distinct.count(:supplier_reference)
    keys = NomenclatureEntry.pluck(:supplier_name, :supplier_reference).to_set
    Supplier.order(:name).filter_map do |s|
      refs = s.products.pluck(:reference)
      next if refs.empty?
      remaining = refs.count { |r| !keys.include?([ s.name, r ]) }
      next if remaining.zero?
      { name: s.name, total: refs.size, done: refs.size - remaining, remaining: remaining }
    end
  end

  # Crée les propositions manquantes des produits non encore numérotés du catalogue.
  def self.prepare_catalog!(supplier_name)
    supplier = Supplier.find_by!(name: supplier_name)
    entries = NomenclatureEntry.where(supplier_name: supplier_name).pluck(:supplier_reference).to_set
    have = where(supplier_name: supplier_name).pluck(:supplier_reference).to_set
    seed = seed_index(supplier_name)
    supplier.products.where.not(reference: entries.to_a + have.to_a).find_each do |p|
      begin
        create!(build_attributes(supplier_name, p, seed[p.reference]))
      rescue ActiveRecord::RecordNotUnique
        next # préparation simultanée (double clic / deux onglets)
      end
    end
  end

  def self.seed_index(supplier_name)
    return {} unless supplier_name == "HG COMMERCIALE" && File.exist?(HGC_SEED)
    @hgc_seed ||= JSON.parse(File.read(HGC_SEED)).group_by { |r| r["supplierReference"] }.transform_values(&:first)
  end

  def self.build_attributes(supplier_name, product, seed)
    attrs = { supplier_name: supplier_name, supplier_reference: product.reference, supplier_designation: product.name,
              price_unit: product.unite }
    if seed && seed["proposedDesignation"].present?
      design, = NomenclatureAgent::Designation.normalize(seed["proposedDesignation"])
      attrs.merge!(n_compta: seed["nCompta"], segmentation1: seed["segmentation1"], segmentation2: seed["segmentation2"],
                   segmentation3: seed["segmentation3"], segmentation4: seed["segmentation4"], abacus_match: seed["match"],
                   induni_designation: design, price_unit: seed["priceUnit"].presence || product.unite)
      attrs[:price_unit] = product.unite if product.unite.present?
    else
      hint = [ product.famille, product.sous_famille, product.sous_sous_famille, product.name ].compact.join(" ")
      row, score = AbacusNomenclature.search(hint, limit: 1).first
      design, = NomenclatureAgent::Designation.normalize(product.name)
      attrs[:induni_designation] = design
      if row && score >= 4
        attrs.merge!(n_compta: row.n_compta, segmentation1: row.famille, segmentation2: row.sous_famille,
                     segmentation3: row.categorie, segmentation4: row.libelle, abacus_match: "proche")
      end
    end
    attrs
  end

  # Réserve le n° INDUNI de chaque proposition classée qui n'en a pas encore. Mêmes classement ABACUS + même
  # désignation INDUNI (dans ce catalogue ou déjà validée ailleurs) = MÊME article générique = même n°.
  # Nouveaux n° attribués dans l'ordre de la segmentation ABACUS (catégorie → libellé), puis désignation.
  def self.assign_planned_references!(supplier_name)
    todo = pending.where(supplier_name: supplier_name, planned_reference: nil).where.not(n_compta: [ nil, "" ]).to_a.select(&:classified?)
    return if todo.empty?
    norm = ->(x) { AbacusNomenclature.norm(x) }
    key = ->(p) { [ (p.solo ? p.id : nil), p.n_compta, norm.(p.segmentation1), norm.(p.segmentation2), norm.(p.segmentation3), norm.(p.segmentation4), norm.(p.induni_designation) ] }
    known = NomenclatureEntry.where.not(induni_designation: [ nil, "" ]).pluck(:n_compta, :segmentation1, :segmentation2, :segmentation3, :segmentation4, :induni_designation, :induni_reference)
                             .to_h { |nc, a, b, c, d, des, ref| [ [ nil, nc, norm.(a), norm.(b), norm.(c), norm.(d), norm.(des) ], ref ] }
    order = {}
    AbacusNomenclature.rows.each_with_index { |r, i| order[[ r.n_compta, norm.(r.sous_famille), norm.(r.categorie), norm.(r.libelle) ]] ||= i }
    taken = Hash.new(0)
    memo = {}
    counter = lambda do |prefix|
      taken[prefix] = [ NomenclatureEntry.where("induni_reference LIKE ?", "#{prefix}%").pluck(:induni_reference).filter_map { |r| r[4, 5].to_i if r.length == 9 }.max.to_i,
                        where("planned_reference LIKE ?", "#{prefix}%").pluck(:planned_reference).filter_map { |r| r[4, 5].to_i if r.to_s.length == 9 }.max.to_i ].max if taken[prefix].zero?
      taken[prefix] += 1
    end
    groups = todo.group_by(&key).sort_by { |_, ps| [ order[[ ps[0].n_compta, norm.(ps[0].segmentation2), norm.(ps[0].segmentation3), norm.(ps[0].segmentation4) ]] || 1_000_000, ps[0].induni_designation.to_s ] }
    transaction do
      groups.each do |k, ps|
        ref = known[k]
        unless ref
          prefix = ps[0].reference_prefix(memo)
          ref = format("%s%05d", prefix, counter.(prefix))
        end
        ps.each { |p| p.update_columns(planned_reference: ref) }
      end
    end
  end

  # Numéro INDUNI retenu pour l'affichage : équivalent repris > n° prévu.
  def display_reference
    reuse_reference.presence || planned_reference
  end

  # --- Numéro INDUNI : FF (2 premiers chiffres du n° compta) + SS (rang de la sous-famille) + NNNNN ---

  def ff
    n_compta.to_s[0, 2]
  end

  # SS : repris des numéros déjà attribués à cette sous-famille ; sinon rang alphabétique ABACUS dans la
  # famille s'il est libre pour ce FF, sinon premier rang libre. Un code n'est jamais réattribué à une autre sous-famille.
  def ss
    used = NomenclatureEntry.where("induni_reference LIKE ?", "#{ff}%")
    known = used.where(segmentation1: segmentation1, segmentation2: segmentation2).limit(1).pick(:induni_reference)
    return known[2, 2] if known
    taken = used.pluck(:induni_reference).map { |r| r[2, 2] }.to_set
    want = AbacusNomenclature.preferred_sub_rank(segmentation1, segmentation2)
    want += 1 while taken.include?(format("%02d", want))
    format("%02d", want)
  end

  # memo : Hash partagé par une requête (évite de relire les références pour chaque article d'une même sous-famille).
  def reference_prefix(memo = nil)
    return "#{ff}#{ss}" unless memo
    memo[[ ff, segmentation1, segmentation2 ]] ||= "#{ff}#{ss}"
  end

  def next_reference
    prefix = reference_prefix
    last = NomenclatureEntry.where("induni_reference LIKE ?", "#{prefix}%").pluck(:induni_reference)
                            .filter_map { |r| r[4, 5].to_i if r.length == 9 }.max.to_i
    format("%s%05d", prefix, last + 1)
  end

  def classified?
    n_compta.present? && segmentation1.present? && segmentation2.present? && segmentation3.present? &&
      AbacusNomenclature.exact?(n_compta, segmentation1, segmentation2, segmentation3, segmentation4)
  end

  # Crée la ligne de nomenclature (réf. INDUNI nouvelle ou reprise d'un équivalent) et clôt la proposition.
  def validate!(user_email, reference: nil)
    raise ArgumentError, "Classement ABACUS incomplet ou inconnu." unless classified?
    raise ArgumentError, "Désignation INDUNI vide." if induni_designation.blank?
    transaction do
      ref = (reference.presence || reuse_reference.presence || planned_reference.presence || next_reference).to_s
      raise ArgumentError, "Référence INDUNI invalide." unless ref.match?(/\A\d{9}\z/)
      entry = NomenclatureEntry.find_or_initialize_by(induni_reference: ref, supplier_name: supplier_name, supplier_reference: supplier_reference)
      entry.update!(n_compta: n_compta, segmentation1: segmentation1, segmentation2: segmentation2, segmentation3: segmentation3,
                    segmentation4: segmentation4, induni_designation: induni_designation,
                    supplier_designation: supplier_designation, price_unit: price_unit, source: "agent",
                    descriptif: descriptif.nil? ? Product.joins(:supplier).where(suppliers: { name: supplier_name }, reference: supplier_reference).pick(:descriptif) : descriptif)
      update!(status: "validated", validated_by: user_email, reuse_reference: ref)
      entry
    end
  end
end
