# Apprentissage de l'agent : quand l'administrateur VALIDE une désignation INDUNI qu'il a corrigée, l'agent
# repère les articles SIMILAIRES encore à traiter et leur applique la même correction.
#
# Similaire = même structure de désignation, seuls les nombres changent (ex. « TUBE PVC SN4 D110 L5.00m »
# et « TUBE PVC SN4 D125 L5.00m »). La correction est relevée mot à mot (mots retirés, ajoutés, remplacés) ;
# les nombres de l'article validé repris dans un mot ajouté sont remplacés par ceux de l'article similaire.
# Jamais touchés : les propositions déjà validées et celles dont la désignation a été corrigée à la main.
module NomenclatureAgent
  module DesignationLearner
    module_function

    NUMBER = /\d+(?:\.\d+)?/

    # before = désignation proposée par l'agent, after = désignation validée. → propositions modifiées.
    def propagate!(proposal, before:, after:)
      x = before.to_s.split
      y = after.to_s.split
      return [] if x.empty? || y.empty? || x == y
      ops = diff(x, y)
      template = template_of(x)
      updated = []
      NomenclatureProposal.pending.where.not(id: proposal.id).where.not(induni_designation: [ nil, "" ])
                          .where("induni_designation LIKE ?", "#{ActiveRecord::Base.sanitize_sql_like(x.first)}%").find_each do |other|
        next if other.proposed_designation.present? && other.proposed_designation != other.induni_designation # corrigée à la main
        z = other.induni_designation.split
        next unless z.size == x.size && template_of(z) == template
        text = apply(ops, x, z)
        next if text.blank?
        design, = NomenclatureAgent::Designation.normalize(text)
        next if design.blank? || design == other.induni_designation
        other.update_columns(proposed_designation: other.proposed_designation.presence || other.induni_designation,
                             induni_designation: design, planned_reference: nil, updated_at: Time.current)
        updated << other
      end
      updated
    end

    def template_of(tokens) = tokens.map { |t| t.gsub(NUMBER, "#") }

    # Plus longue sous-suite commune → [[:keep, i] | [:del, i] | [:ins, "mot"]]
    def diff(x, y)
      lcs = Array.new(x.size + 1) { Array.new(y.size + 1, 0) }
      (x.size - 1).downto(0) do |i|
        (y.size - 1).downto(0) do |j|
          lcs[i][j] = x[i] == y[j] ? lcs[i + 1][j + 1] + 1 : [ lcs[i + 1][j], lcs[i][j + 1] ].max
        end
      end
      ops = []
      i = j = 0
      while i < x.size && j < y.size
        if x[i] == y[j] then ops << [ :keep, i ]; i += 1; j += 1
        elsif lcs[i + 1][j] >= lcs[i][j + 1] then ops << [ :del, i ]; i += 1
        else ops << [ :ins, y[j] ]; j += 1
        end
      end
      ops << [ :del, i ] and i += 1 while i < x.size
      ops << [ :ins, y[j] ] and j += 1 while j < y.size
      ops
    end

    def apply(ops, x, z)
      map = number_map(x, z)
      out = ops.filter_map do |op, v|
        case op
        when :keep then z[v]
        when :ins then v.gsub(NUMBER) { |n| map[n] || n }
        end
      end
      out.join(" ")
    end

    # Nombre de l'article validé → nombre de l'article similaire (seulement si sans ambiguïté).
    def number_map(x, z)
      pairs = x.zip(z).flat_map { |a, b| a.scan(NUMBER).zip(b.scan(NUMBER)) }
      grouped = pairs.group_by(&:first)
      grouped.each_with_object({}) { |(n, ps), h| vals = ps.map(&:last).uniq; h[n] = vals.first if vals.size == 1 }
    end
  end
end
