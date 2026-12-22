# Bibliothèque d'articles Induni (onglet « Nomenclature Induni ») :
# réservée aux administrateurs. Ne renvoie aucun prix.
class Api::NomenclatureInduniController < ApplicationController
  skip_before_action :verify_authenticity_token
  before_action :require_admin

  def index
    keys = NomenclatureEntry.catalog_keys
    render json: NomenclatureEntry.ordered.map { |e|
      {
        id:                  e.id,
        nCompta:             e.n_compta,
        segmentation1:       e.segmentation1,
        segmentation2:       e.segmentation2,
        segmentation3:       e.segmentation3,
        segmentation4:       e.segmentation4,
        induniReference:     e.induni_reference,
        induniDesignation:   e.induni_designation,
        supplierName:        e.supplier_name,
        supplierReference:   e.supplier_reference,
        supplierDesignation: e.supplier_designation,
        priceUnit:           e.price_unit,
        searchKeywords:      e.search_keywords,
        inCatalog:           keys.include?([ e.supplier_name, e.supplier_reference ])
      }
    }
  end

  # Catalogues pas encore entièrement traités (menu déroulant).
  def catalogs
    render json: NomenclatureProposal.catalogs_to_process
  end

  # Arborescence catalogue › famille › sous-famille › détail (articles e-shop restant à traiter).
  def tree
    render json: NomenclatureProposal.tree
  end

  # Propositions de l'agent : classement ABACUS, désignation, équivalences éventuelles.
  # `supplier` = un catalogue entier (historique) ; `suppliers[]` (un ou plusieurs catalogues e-shop) avec
  # filtres optionnels famille / sous_famille / sous_sous_famille = seulement les articles visibles sur l'e-shop.
  def proposals
    legacy = params[:supplier].present?
    names = legacy ? [ params[:supplier].to_s ] : Array(params[:suppliers]).map(&:to_s).reject(&:blank?).uniq
    return render json: { error: "Choisis au moins un catalogue ou une famille." }, status: :unprocessable_entity if names.empty? && params[:famille].blank?
    names = Supplier.order(:name).pluck(:name) if names.empty?
    known = Supplier.where(name: names).pluck(:name)
    return render json: { error: "Catalogue inconnu." }, status: :not_found if known.empty? || (legacy && known.size != names.size)
    items = []
    known.sort.each do |name|
      scope = legacy ? Product.joins(:supplier).where(suppliers: { name: name }) : NomenclatureProposal.eshop_products.where(suppliers: { name: name })
      unless legacy
        scope = scope.where(famille: params[:famille]) if params[:famille].present?
        scope = scope.where(sous_famille: params[:sous_famille]) if params[:sous_famille].present?
        scope = scope.where(sous_sous_famille: params[:sous_sous_famille]) if params[:sous_sous_famille].present?
      end
      refs = scope.pluck(:reference)
      next if refs.empty?
      NomenclatureProposal.prepare_catalog!(name, scope)
      NomenclatureProposal.assign_planned_references!(name)
      pending = NomenclatureProposal.pending.where(supplier_name: name, supplier_reference: refs).order(:supplier_reference).to_a
      products = scope.index_by(&:reference)
      eq = NomenclatureAgent::Equivalences.new(name)
      memo = {}
      siblings = pending.select(&:planned_reference).group_by(&:planned_reference)
      items.concat(pending.map { |p| proposal_json(p, products[p.supplier_reference], eq, memo, siblings) })
    end
    render json: {
      supplier: known.join(", "),
      validatedCount: NomenclatureEntry.where(supplier_name: known).count,
      items: items
    }
  end

  # Modification par l'administrateur : désignation, classement ABACUS, référence reprise d'un équivalent.
  def update_proposal
    p = NomenclatureProposal.pending.find(params[:id])
    attrs = {}
    if params.key?(:induniDesignation)
      design, = NomenclatureAgent::Designation.normalize(params[:induniDesignation])
      attrs[:induni_designation] = design
    end
    attrs[:descriptif] = params[:descriptif].to_s.strip if params.key?(:descriptif)
    if params.key?(:nCompta)
      attrs.merge!(n_compta: params[:nCompta].to_s, segmentation1: params[:segmentation1], segmentation2: params[:segmentation2],
                   segmentation3: params[:segmentation3], segmentation4: params[:segmentation4].presence, abacus_match: "exacte")
      attrs[:reuse_reference] = nil
    end
    attrs[:reuse_reference] = params[:reuseReference].presence if params.key?(:reuseReference)
    attrs[:planned_reference] = nil if attrs.key?(:induni_designation) || attrs.key?(:n_compta)
    p.update!(attrs)
    NomenclatureProposal.assign_planned_references!(p.supplier_name) if attrs.key?(:planned_reference)
    product = Product.joins(:supplier).find_by(suppliers: { name: p.supplier_name }, reference: p.supplier_reference)
    render json: proposal_json(p.reload, product, nil)
  rescue ActiveRecord::RecordNotFound
    render json: { error: "Proposition introuvable ou déjà validée." }, status: :not_found
  end

  def validate_proposal
    p = NomenclatureProposal.pending.find(params[:id])
    before = p.proposed_designation.presence || p.induni_designation
    if params.key?(:induniDesignation)
      design, = NomenclatureAgent::Designation.normalize(params[:induniDesignation])
      p.induni_designation = design
    end
    p.reuse_reference = params[:reuseReference].presence if params.key?(:reuseReference)
    warnings = NomenclatureAgent::Designation.normalize(p.induni_designation).last
    if warnings.any? && !ActiveModel::Type::Boolean.new.cast(params[:force])
      return render json: { error: warnings.join(" · "), needsForce: true }, status: :unprocessable_entity
    end
    entry = p.validate!(current_user.email)
    # L'agent apprend : la même correction est appliquée aux articles similaires pas encore validés.
    similar = NomenclatureAgent::DesignationLearner.propagate!(p, before: before, after: p.induni_designation)
    render json: { success: true, induniReference: entry.induni_reference,
                   similarUpdated: similar.size, similar: similar.first(20).map { |o| { id: o.id, supplierReference: o.supplier_reference, induniDesignation: o.induni_designation } } }
  rescue ActiveRecord::RecordNotFound
    render json: { error: "Proposition introuvable ou déjà validée." }, status: :not_found
  rescue ArgumentError, ActiveRecord::RecordInvalid => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  # « La nomenclature proposée n'est pas la bonne » : l'agent cherche d'autres lignes ABACUS d'après l'indication.
  def reclassify
    p = NomenclatureProposal.pending.find(params[:id])
    hint = params[:hint].to_s.strip
    text = hint.presence || [ p.supplier_designation, p.induni_designation ].compact.join(" ")
    # Hors de la ligne actuelle ; une indication libre passe avant la désignation de l'article.
    candidates = AbacusNomenclature.search(text, limit: 10).reject do |r, _|
      r.n_compta == p.n_compta && r.libelle == p.segmentation4 && r.categorie == p.segmentation3
    end.first(8)
    render json: { hint: hint, candidates: candidates.map { |r, s| r.to_h_json.merge(score: s.round(1)) } }
  rescue ActiveRecord::RecordNotFound
    render json: { error: "Proposition introuvable ou déjà validée." }, status: :not_found
  end

  # Recherche d'un article (tous catalogues) à lier à la main comme équivalent.
  def products
    q = params[:q].to_s.strip
    return render json: [] if q.length < 2
    scope = Product.joins(:supplier)
    if q.match?(/\A[\w.-]*\d[\w.-]*\z/)
      scope = scope.where("products.reference LIKE ?", "#{Product.sanitize_sql_like(q)}%")
    else
      AbacusNomenclature.norm(q).split.first(5).each { |w| scope = scope.where("LOWER(products.name) LIKE ?", "%#{Product.sanitize_sql_like(w)}%") }
    end
    rows = scope.limit(10).pluck("suppliers.name", "products.reference", "products.name", "products.unite")
    refs = NomenclatureEntry.where(supplier_reference: rows.map { |r| r[1] }).pluck(:supplier_name, :supplier_reference, :induni_reference).to_h { |a, b, c| [ [ a, b ], c ] }
    render json: rows.map { |sn, ref, nm, un| { supplier: sn, reference: ref, name: nm, unite: un, induniReference: refs[[ sn, ref ]] } }
  end

  # Équivalences libres : « add » lie un article (n° INDUNI repris s'il en a un), « remove » écarte une suggestion.
  def equivalence
    p = NomenclatureProposal.pending.find(params[:id])
    sn, ref = params[:supplier].to_s, params[:reference].to_s
    entry = NomenclatureEntry.find_by(supplier_name: sn, supplier_reference: ref)
    other = NomenclatureProposal.pending.where.not(id: p.id).find_by(supplier_name: sn, supplier_reference: ref)
    case params[:act]
    when "add"
      return render json: { error: "Article introuvable." }, status: :not_found unless Product.joins(:supplier).exists?(suppliers: { name: sn }, reference: ref)
      p.add_link(sn, ref)
      if entry
        p.reuse_reference = entry.induni_reference
      elsif other
        NomenclatureProposal.assign_planned_references!(other.supplier_name) if other.planned_reference.blank?
        other.reload
        p.planned_reference = other.display_reference if other.display_reference.present? && p.classified?
        p.solo = false
      end
    when "remove"
      p.remove_link(sn, ref)
      p.reuse_reference = nil if entry && p.reuse_reference == entry.induni_reference
      if other && other.display_reference.present? && other.display_reference == p.planned_reference
        p.solo = true
        p.planned_reference = nil
      end
    else
      return render json: { error: "Action inconnue." }, status: :unprocessable_entity
    end
    p.save!
    NomenclatureProposal.assign_planned_references!(p.supplier_name)
    render json: { success: true }
  rescue ActiveRecord::RecordNotFound
    render json: { error: "Proposition introuvable ou déjà validée." }, status: :not_found
  end

  # Recherche libre dans la nomenclature ABACUS (n° compta › famille › sous-famille › catégorie › libellé).
  def abacus
    render json: AbacusNomenclature.search(params[:q].to_s, limit: 12).map { |r, s| r.to_h_json.merge(score: s.round(1)) }
  end

  private

  def proposal_json(p, product, eq, memo = nil, siblings = nil)
    design, warnings = NomenclatureAgent::Designation.normalize(p.induni_designation)
    equivalences = product && eq ? eq.for(product, design) : []
    # Même article générique DANS CE catalogue : même classement ABACUS + même désignation INDUNI = même n° prévu.
    (siblings && p.planned_reference ? siblings[p.planned_reference] : []).to_a.each do |o|
      next if o.id == p.id
      equivalences << { verdict: "ÉQUIVALENT", supplier: o.supplier_name, reference: o.supplier_reference, name: o.supplier_designation,
                        unite: o.price_unit, induniReference: nil, sameCatalog: true,
                        reasons: "Même catalogue : même classement ABACUS et même désignation INDUNI — même référence INDUNI proposée" }
    end
    excluded = p.excluded_link_list
    equivalences = equivalences.reject { |e| excluded.include?([ e[:supplier], e[:reference] ]) }
    p.manual_link_list.each do |sn, ref|
      next if equivalences.any? { |e| e[:supplier] == sn && e[:reference] == ref }
      pr = Product.joins(:supplier).find_by(suppliers: { name: sn }, reference: ref)
      next unless pr
      eref = NomenclatureEntry.find_by(supplier_name: sn, supplier_reference: ref)&.induni_reference
      equivalences << { verdict: "ÉQUIVALENT", supplier: sn, reference: ref, name: pr.name, unite: pr.unite, induniReference: eref,
                        manual: true, sameCatalog: sn == p.supplier_name, reasons: "Lié à la main par l'administrateur" }
    end
    reusable = equivalences.find { |e| e[:induniReference].present? }
    {
      id: p.id,
      supplierName: p.supplier_name,
      famille: product&.famille, sousFamille: product&.sous_famille, sousSousFamille: product&.sous_sous_famille,
      supplierReference: p.supplier_reference,
      supplierDesignation: p.supplier_designation,
      descriptif: p.descriptif.nil? ? product&.descriptif : p.descriptif,
      priceUnit: p.price_unit,
      nCompta: p.n_compta, segmentation1: p.segmentation1, segmentation2: p.segmentation2,
      segmentation3: p.segmentation3, segmentation4: p.segmentation4,
      abacusMatch: p.abacus_match,
      classified: p.classified?,
      induniDesignation: design,
      warnings: warnings,
      categoryCode: NomenclatureAgent::Designation.category_code(design),
      referencePrefix: (p.classified? ? p.reference_prefix(memo) : nil),
      plannedReference: p.display_reference,
      reuseReference: p.reuse_reference,
      suggestedReuse: reusable && reusable[:induniReference],
      equivalences: equivalences
    }
  end


  def require_admin
    render json: { error: "Accès réservé aux administrateurs." }, status: :forbidden unless current_user&.admin?
  end
end
