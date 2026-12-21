# Équivalences d'un article avec ceux des AUTRES catalogues (uniquement s'il en existe) :
#  - même `equivalence_key` + même unité  → ÉQUIVALENT (même article générique, plusieurs références fournisseurs) ;
#  - même désignation INDUNI déjà validée  → IDENTIQUE à une référence INDUNI existante (à reprendre) ;
#  - mêmes nombres/dimensions et mots très proches, même unité → PROCHE (SUBSTITUABLE ? — décision d'un responsable).
# Aucun prix n'est lu. L'agent propose, une personne décide.
module NomenclatureAgent
  class Equivalences
    MIN_SHARED = 2
    MIN_RATIO = 0.6
    LIMIT = 4

    def initialize(supplier_name)
      @supplier_name = supplier_name
      @others = Product.joins(:supplier).where.not(suppliers: { name: supplier_name })
                       .pluck("products.id", "suppliers.name", "products.reference", "products.name", "products.unite", "products.equivalence_key")
                       .map { |id, sn, ref, nm, un, ek| { id: id, supplier: sn, reference: ref, name: nm.to_s, unite: un.to_s.downcase.strip, key: ek, tokens: AbacusNomenclature.tokens(nm) } }
      @by_token = Hash.new { |h, k| h[k] = [] }
      @others.each { |o| o[:tokens].each { |t| @by_token[t] << o } }
      @by_key = @others.select { |o| o[:key].present? }.group_by { |o| o[:key] }
      @entries = NomenclatureEntry.where.not(supplier_name: supplier_name).to_a
      @ref_by_item = NomenclatureEntry.pluck(:supplier_name, :supplier_reference, :induni_reference).to_h { |s, r, i| [ [ s, r ], i ] }
      @entry_by_design = @entries.select { |e| e.induni_designation.present? }.group_by { |e| AbacusNomenclature.norm(e.induni_designation) }
    end

    # product: Product ; designation: désignation INDUNI proposée (ou nil). → [{verdict, ...}]
    def for(product, designation)
      found = []
      key = product.equivalence_key
      unit = product.unite.to_s.downcase.strip
      (@by_key[key] || []).each do |o|
        next if key.blank? || o[:unite] != unit
        found << hit("ÉQUIVALENT", o, "Même clé d'équivalence et même unité (#{unit})")
      end
      if designation.present?
        (@entry_by_design[AbacusNomenclature.norm(designation)] || []).each do |e|
          next if found.any? { |f| f[:supplier] == e.supplier_name && f[:reference] == e.supplier_reference }
          found << { verdict: "IDENTIQUE", supplier: e.supplier_name, reference: e.supplier_reference, name: e.supplier_designation,
                     unite: e.price_unit, induniReference: e.induni_reference, reasons: "Même désignation INDUNI déjà validée" }
        end
      end
      found.concat(close_matches(product, unit, found))
      found.uniq { |f| [ f[:supplier], f[:reference] ] }.first(LIMIT)
    end

    private

    def hit(verdict, o, why)
      { verdict: verdict, supplier: o[:supplier], reference: o[:reference], name: o[:name], unite: o[:unite],
        induniReference: @ref_by_item[[ o[:supplier], o[:reference] ]], reasons: why }
    end

    def close_matches(product, unit, already)
      toks = AbacusNomenclature.tokens(product.name)
      nums = toks.select { |t| t.match?(/\d/) }.to_set
      return [] if toks.size < 2
      cands = Hash.new(0)
      toks.each { |t| @by_token[t].each { |o| cands[o] += 1 } if @by_token.key?(t) && @by_token[t].size < 400 }
      cands.filter_map do |o, shared|
        next if shared < MIN_SHARED || o[:unite] != unit
        next if already.any? { |f| f[:supplier] == o[:supplier] && f[:reference] == o[:reference] }
        onums = o[:tokens].select { |t| t.match?(/\d/) }.to_set
        next if nums != onums
        ratio = shared.to_f / [ toks.size, o[:tokens].size ].max
        next if ratio < MIN_RATIO
        [ ratio, hit("PROCHE", o, "Mêmes dimensions/nombres (#{nums.to_a.join(' ').presence || 'aucun'}) et #{(ratio * 100).round} % de mots communs — substitution à valider par un responsable") ]
      end.sort_by { |r, _| -r }.first(LIMIT).map(&:last)
    end
  end
end
