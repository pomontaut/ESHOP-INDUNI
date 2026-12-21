# Désignation d'article générique INDUNI (agent « Nomenclature articles INDUNI »).
# Structure fixe : NOM GÉNÉRIQUE → TYPE/MATÉRIAU → NORME/CLASSE → DIMENSIONS → CARACTÉRISTIQUE.
# Cette classe applique les règles d'ÉCRITURE (majuscules sans accents, unités collées en minuscules, D110,
# virgule décimale → point, pas de conditionnement ni de marque, ≤ 60 caractères) ; elle n'invente jamais
# une classe, une norme ou une dimension : ce qui manque est signalé, pas deviné.
module NomenclatureAgent
  module Designation
    MAX_LENGTH = 60
    UNITS = { "MM" => "mm", "CM" => "cm", "M" => "m", "M2" => "m2", "M3" => "m3", "ML" => "ml", "KG" => "kg",
              "G" => "g", "T" => "t", "L" => "l", "V" => "V", "W" => "W" }.freeze
    ALLOWED_ABBREVIATIONS = %w[PCE ALU INOX GALVA ZINGUE CTP OSB3 EPS XPS PIR PU MS PVC PE PP SN SDR PN DN SDS-PLUS SDS-MAX GRK J].freeze
    # Conditionnement : jamais dans la désignation (va dans le descriptif).
    PACKAGING = /\b(?:(?:EN|AU|PAR|DE)\s+)?(?:SACS?|PALETTES?|BOITES?|ROULEAUX?|BIDONS?|CARTOUCHES?|BOTTES?|PAQUETS?|SEAUX?|FUTS?|BIG[- ]?BAGS?|COND(?:ITIONNEMENT)?\.?|LOT)\b(?:\s*(?:DE\s+)?\d+(?:\.\d+)?\s*(?:KG|L|M|PCS?|PCE|PIECES?)\b)?/
    STOP_WORDS = %w[DE DU DES D POUR AVEC LE LA LES UN UNE AU AUX].freeze
    BRANDS = %w[OPTIMO VIGIER VICAT HOLCIM FLUMROC FOAMGLAS SWISSPOR SIKA HILTI CANPLAST WAVIN PIPELIFE HEIDELBERG JURA SAURER
                HAURATON ACO MBT MAPEI SCHOMBURG ALZO EFCO CONSTRI TAM PNR FOREX KNAUF ISOVER ROCKWOOL DOW BAUMIT].freeze

    module_function

    # → [désignation normalisée, [avertissements]]
    def normalize(text)
      raw = text.to_s.gsub(/[Øø⌀]\s*(\d+(?:[.,]\d+)?)\s*(?:mm)?/i, 'D\1').gsub(/[Øø⌀]/, "D")
      raw = raw.tr("–—−", "---").tr("’´`", "'''").tr("×", "x")
      s = I18n.transliterate(raw).upcase.delete("?")
      s = s.gsub(/\b[DLS]'/, " ").tr("'", " ")
      # Préfixes de dimension de la structure : D110, L5.00m, EP27mm, H500mm
      s = s.gsub(/\bDIAM(?:ETRE)?\.?\s*=?\s*(?=\d)/, "D")
      s = s.gsub(/\bLONG(?:UEUR)?\.?\s*=?\s*(?=\d)/, "L")
      s = s.gsub(/\b(?:EPAISSEUR|EPAIS\.?|EP\.?)\s*=?\s*(?=\d)/, "EP")
      s = s.gsub(/\b(?:HAUTEUR|HAUT\.?)\s*=?\s*(?=\d)/, "H")
      s = s.gsub(/\b([DLH]|EP)\s*=\s*(?=\d)/, '\1')
      s = s.gsub(/(?<=\d)\s*-\s*(?=[A-Z])/, " ").gsub(/\s+-\s+/, " ")
      s = s.gsub(/\bPCES?\b/, "PCE")
      s = s.gsub(/(\d),(\d)/, '\1.\2')
      s = s.gsub(PACKAGING, " ")
      s = s.gsub(/[;,]+/, " ").gsub(/\s+\/\s+/, " ").gsub(/\(|\)/, " ")
      s = s.gsub(/\b(?:#{BRANDS.join('|')})\b/, " ")
      s = s.gsub(/\bPEHD\b/, "PE").gsub(/\bPVC-?U\b/, "PVC")
      s = s.gsub(/(\d(?:\.\d+)?)\s*(MM|CM|ML|M2|M3|KG|M|T|L|G|V|W)\b/) { "#{$1}#{UNITS[$2]}" }
      s = s.gsub(/(\d)\s*[X×]\s*(?=\d)/, '\1x')
      s = s.split.reject { |w| STOP_WORDS.include?(w) }.join(" ")
      s = s.gsub(/\s+[-–]+(?=\s|\z)/, "").sub(/\A[-\s]+/, "").sub(/[-\s]+\z/, "").squeeze(" ").strip
      warnings = []
      warnings << "À COMPLÉTER : désignation vide" if s.empty?
      warnings << "#{s.length} caractères (max #{MAX_LENGTH}) : abréger avec le lexique sans retirer d'information obligatoire" if s.length > MAX_LENGTH
      warnings << "Séparateur interdit (virgule, point-virgule ou barre)" if s.match?(/[,;]|\s\/\s/)
      [ s, warnings ]
    end

    # Code catégorie de l'agent (CIM, CAN, BOI…) d'après le texte et la segmentation ABACUS : indicatif.
    CATEGORY_RULES = [
      [ "CIM", /\ACIMENT\b/ ], [ "MOR", /\bMORTIER\b/ ], [ "BPE", /\bBETON SEC\b/ ], [ "ADJ", /\bADJUVANT\b/ ],
      [ "GEO", /\bGEOTEXTILE\b|\bGEOMEMBRANE\b/ ], [ "CNV", /\bCANIVEAU\b/ ], [ "GRL", /\bCAILLEBOTIS\b/ ],
      [ "FON", /\bFONTE\b|\bTAMPON\b/ ], [ "LIN", /\bLINTEAU\b/ ], [ "DIS", /\bDISTANCEUR\b/ ], [ "TAQ", /\bTAQUET\b|\bCALE\b/ ],
      [ "TRE", /\bTREILLIS\b/ ], [ "ARM", /\bACIER\b.*\bARMATURE\b|\bARMATURE\b/ ], [ "LIG", /\bLIGATURE\b|\bFIL\b/ ],
      [ "CAA", /\b(?:COUDE|MANCHON|CULOTTE|EMBRANCHEMENT|REDUCTION|BOUCHON|REGARD|TE|PIECE)\b/ ],
      [ "CAN", /\b(?:TUBE|TUYAU)\b/ ], [ "ISO", /\b(?:ISOLANT|EPS|XPS|LAINE|PIR|PUR)\b/ ],
      [ "COF", /\b(?:COFFRAGE)\b/ ], [ "BOI", /\b(?:BOIS|CARRELET|PLANCHE|LAMBOURDE|PLATEAU|POUTRELLE|OSB\d?)\b/ ],
      [ "COL", /\b(?:COLLE|MASTIC|SILICONE)\b/ ], [ "BAN", /\bBANDE\b|\bJOINT\b/ ], [ "VIS", /\b(?:VIS|BOULON|CHEVILLE)\b/ ],
      [ "PAN", /\bPANNEAU\b/ ], [ "PIE", /\bPIERRE\b|\bPAVE\b|\bDALLE\b/ ], [ "GRA", /\b(?:GRAVIER|SABLE|GRAVE|GRANULAT)\b/ ],
      [ "PRE", /\b(?:ANNEAU|CONE|REHAUSSE|DALLE BETON|ELEMENT)\b/ ], [ "OUT", /\b(?:MARTEAU|PELLE|PIOCHE|OUTIL)\b/ ]
    ].freeze

    def category_code(designation)
      d = designation.to_s
      CATEGORY_RULES.find { |_, re| d.match?(re) }&.first
    end
  end
end
