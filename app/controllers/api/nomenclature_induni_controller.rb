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

  # Propositions de l'agent pour un catalogue : classement ABACUS, désignation, équivalences éventuelles.
  def proposals
    name = params[:supplier].to_s
    return render json: { error: "Catalogue inconnu." }, status: :not_found unless Supplier.exists?(name: name)
    NomenclatureProposal.prepare_catalog!(name)
    NomenclatureProposal.assign_planned_references!(name)
    pending = NomenclatureProposal.pending.where(supplier_name: name).order(:supplier_reference).to_a
    products = Product.joins(:supplier).where(suppliers: { name: name }, reference: pending.map(&:supplier_reference)).index_by(&:reference)
    eq = NomenclatureAgent::Equivalences.new(name)
    render json: {
      supplier: name,
      validatedCount: NomenclatureEntry.where(supplier_name: name).count,
      items: (memo = {}; siblings = pending.select(&:planned_reference).group_by(&:planned_reference); pending.map { |p| proposal_json(p, products[p.supplier_reference], eq, memo, siblings) })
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
    if params.key?(:nCompta)
      attrs.merge!(n_compta: params[:nCompta].to_s, segmentation1: params[:segmentation1], segmentation2: params[:segmentation2],
                   segmentation3: params[:segmentation3], segmentation4: params[:segmentation4].presence, abacus_match: "exacte")
      attrs[:reuse_reference] = nil
    end
    attrs[:reuse_reference] = params[:reuseReference].presence if params.key?(:reuseReference)
    attrs[:planned_reference] = nil if attrs.key?(:induni_designation) || attrs.key?(:n_compta)
    p.update!(attrs)
    NomenclatureProposal.assign_planned_references!(p.supplier_name) if attrs.key?(:planned_reference)
    render json: proposal_json(p.reload, nil, nil)
  rescue ActiveRecord::RecordNotFound
    render json: { error: "Proposition introuvable ou déjà validée." }, status: :not_found
  end

  def validate_proposal
    p = NomenclatureProposal.pending.find(params[:id])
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
    render json: { success: true, induniReference: entry.induni_reference }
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
    reusable = equivalences.find { |e| e[:induniReference].present? }
    {
      id: p.id,
      supplierReference: p.supplier_reference,
      supplierDesignation: p.supplier_designation,
      descriptif: product&.descriptif,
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
