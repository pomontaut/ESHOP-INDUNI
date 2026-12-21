# Nomenclature ABACUS (classeur « Base Articles pour import ABACUS ») : n° compta › Famille › Sous-famille ›
# Catégorie › Libellé (+ unité). Source = db/seed_data/abacus_nomenclature.json (script/build_abacus_json.py).
# Sert de base à la nomenclature INDUNI : segmentation 1-4 = Famille / Sous-famille / Catégorie / Libellé,
# et référence INDUNI = FF (2 premiers chiffres du n° compta) SS (rang de la sous-famille) NNNNN.
class AbacusNomenclature
  PATH = Rails.root.join("db/seed_data/abacus_nomenclature.json")

  Row = Struct.new(:n_compta, :famille, :sous_famille, :categorie, :libelle, :unite, keyword_init: true) do
    def to_h_json
      { nCompta: n_compta, segmentation1: famille, segmentation2: sous_famille, segmentation3: categorie,
        segmentation4: libelle, unite: unite }
    end
  end

  class << self
    def rows
      @rows ||= begin
        JSON.parse(File.read(PATH)).map do |r|
          Row.new(n_compta: r["nCompta"], famille: r["famille"], sous_famille: r["sousFamille"], categorie: r["categorie"],
                  libelle: r["libelle"], unite: r["unite"])
        end
      end
    end

    def reset!
      @rows = nil
      @exact_index = nil
    end

    def norm(s)
      I18n.transliterate(s.to_s).downcase.gsub(/[^a-z0-9.]+/, " ").strip
    end

    def stem(token)
      token.length > 3 && token.match?(/[sx]\z/) ? token[0..-2] : token
    end

    def tokens(s)
      norm(s).split.map { |t| stem(t) }.reject { |t| t.length < 2 }.uniq
    end

    # Ligne ABACUS exacte pour (n° compta, niv. 1-4) ; niv. 4 facultatif. Index mémorisé (appelé pour chaque article).
    def exact?(n_compta, s1, s2, s3, s4 = nil)
      @exact_index ||= begin
        full = Set.new
        part = Set.new
        rows.each do |r|
          k = [ r.n_compta, norm(r.famille), norm(r.sous_famille), norm(r.categorie) ]
          part << k
          full << k + [ norm(r.libelle) ]
        end
        [ part, full ]
      end
      key = [ n_compta.to_s, norm(s1), norm(s2), norm(s3) ]
      s4.blank? ? @exact_index[0].include?(key) : @exact_index[1].include?(key + [ norm(s4) ])
    end

    # Meilleures lignes ABACUS pour un texte libre (désignation, indication de l'utilisateur…).
    # Score = part des mots du texte retrouvés dans la ligne (libellé et catégorie pèsent le plus) ;
    # les nombres doivent correspondre s'ils figurent dans le libellé.
    def search(text, limit: 8)
      want = tokens(text)
      return [] if want.empty?
      nums = want.select { |t| t.match?(/\d/) }
      scored = rows.filter_map do |r|
        lib = tokens(r.libelle)
        cat = tokens(r.categorie)
        ctx = tokens("#{r.famille} #{r.sous_famille}")
        hit_l = (want & lib).size
        hit_c = (want & cat).size
        hit_x = (want & ctx).size
        score = hit_l * 3.0 + hit_c * 2.0 + hit_x * 1.0
        next if score.zero?
        lib_nums = lib.select { |t| t.match?(/\d/) }
        score -= 2.0 * (lib_nums - nums).size
        score += 1.5 * (lib_nums & nums).size
        # normalisé par la taille du libellé pour ne pas favoriser les libellés longs
        score = score / (1.0 + 0.15 * lib.size)
        [ score, r ]
      end
      scored.sort_by { |s, r| [ -s, r.libelle.to_s.length ] }.first(limit).map { |s, r| [ r, s ] }
    end

    # Rang de la sous-famille dans sa famille ABACUS (ordre alphabétique sans accents/casse), pour une
    # sous-famille encore jamais numérotée.
    def preferred_sub_rank(famille, sous_famille)
      subs = rows.select { |r| norm(r.famille) == norm(famille) }.map { |r| norm(r.sous_famille) }.uniq.sort
      (subs.index(norm(sous_famille)) || subs.size) + 1
    end
  end
end
