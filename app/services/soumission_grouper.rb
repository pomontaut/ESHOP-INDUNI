# Regroupe AUTOMATIQUEMENT les positions extraites par famille d'article (armatures, coffrages, isolants…),
# sans jamais les fusionner : chaque position garde sa ligne, sa page, son n° et sa quantité. Plusieurs lots
# d'armature repérés sur des pages différentes se retrouvent donc les uns après les autres, dans l'ordre de
# la soumission (page puis n° de position). Les groupes sont classés selon leur première apparition.
class SoumissionGrouper
  FAMILIES = [
    [ "Armatures",            /armature|acier\s*b\s*500|b\s*500\s*[ab]|treillis|ronds? (?:à|a) b[ée]ton|distanceur|ligature/i ],
    [ "Coffrages",            /coffrage|étayage|etayage|banche/i ],
    [ "Béton",                /b[ée]ton|\bbpe\b|ciment|mortier|chape/i ],
    [ "Isolation",            /isolant|isolation|xps|eps|laine|polystyr/i ],
    [ "Étanchéité",           /[ée]tanch|bitume|barrapren|sikadur|combiflex|waterstop|bande d'|joint/i ],
    [ "Canalisations",        /tuyau|canalisation|drainage|regard|pvc|\bpe\b|\bpp\b/i ],
    [ "Maçonnerie",           /brique|plot|parpaing|linteau|maçonn|macon/i ],
    [ "Fixations / Divers",   /cheville|ancrage|goujon|vis\b|boulon|scell/i ]
  ].freeze
  OTHER = "Autres".freeze

  def self.family(item)
    text = "#{item[:designation]} #{item[:chapter]}"
    FAMILIES.find { |_, rx| item[:designation].to_s.match?(rx) }&.first ||
      FAMILIES.find { |_, rx| text.match?(rx) }&.first || OTHER
  end

  # => mêmes lignes (aucune fusion, aucune quantité additionnée), + `group`, regroupées et ordonnées.
  def self.call(items)
    items = items.map { |i| i.to_h.symbolize_keys }
    tagged = items.each_with_index.map { |it, n| it.merge(group: family(it), _n: n) }
    order = tagged.map { |t| t[:group] }.uniq
    tagged.sort_by { |t| [ order.index(t[:group]), t[:page].to_i, t[:_n] ] }.map { |t| t.except(:_n) }
  end
end
