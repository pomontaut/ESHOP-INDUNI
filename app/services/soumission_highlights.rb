require "pdf/reader"

# Repère les SURLIGNAGES d'un PDF de soumission à partir de sa structure (annotations « Highlight » :
# couleur + zones QuadPoints), puis relit le texte situé sous chaque zone. Fiable, contrairement à une
# lecture « à l'œil » de l'image : la couleur est exacte et aucun surlignage n'est oublié.
#
# Couleurs (RGB 0-1, tolérance TOLERANCE) :
#   jaune                    => "jaune"  (fourniture seule)
#   orange, rose pâle        => "autre"  (fourniture et pose)
#   cyan clair, vert, turquoise => IGNORÉES (blocs de chapitre / démolitions : jamais chiffrés)
#   toute autre couleur      => "autre"
# Seul le texte des annotations Highlight compte : les aplats dessinés dans le contenu des pages sont
# des fonds de mise en page, pas des surlignages. Les notes manuscrites (FreeText : « 56 pces »,
# « Fourniture BPE »…) sont renvoyées à part, à titre d'information.
class SoumissionHighlights
  TOLERANCE = 0.03
  YELLOW = [ 1.0, 1.0, 0.0 ].freeze
  ORANGE = [ 1.0, 0.68, 0.36 ].freeze
  ROSE = [ 1.0, 0.89, 0.88 ].freeze
  IGNORED = {
    "cyan clair" => [ 0.75, 1.0, 1.0 ],
    "vert" => [ 0.6, 0.98, 0.6 ],
    "turquoise" => [ 0.69, 0.93, 0.93 ]
  }.freeze

  Highlight = Struct.new(:page, :color, :kind, :text, keyword_init: true)

  attr_reader :notes

  def initialize(pdf_bytes) = @pdf_bytes = pdf_bytes

  # => [Highlight(page:, color:, kind: "jaune"|"autre", text:)] — couleurs ignorées exclues.
  def highlights
    @highlights ||= scan.first
  end

  def notes
    scan
    @notes
  end

  # Nombre de surlignages écartés (cyan clair, vert, turquoise).
  def ignored_count
    scan
    @ignored
  end

  def self.classify(rgb)
    return nil unless rgb.is_a?(Array) && rgb.size == 3
    rgb = rgb.map(&:to_f)
    return [ "ignoré", nil ] if IGNORED.any? { |_, c| close?(rgb, c) }
    return [ "jaune", "jaune" ] if close?(rgb, YELLOW)
    return [ "orange", "autre" ] if close?(rgb, ORANGE)
    return [ "rose", "autre" ] if close?(rgb, ROSE)
    [ "autre couleur", "autre" ]
  end

  def self.ignored_name(rgb)
    rgb = rgb.map(&:to_f)
    IGNORED.find { |_, c| close?(rgb, c) }&.first
  end

  def self.close?(a, b) = a.zip(b).all? { |x, y| (x - y).abs <= TOLERANCE }

  private

  def scan
    return [ @highlights, @notes ] if @scanned
    @highlights = []
    @notes = []
    @ignored = 0
    reader = PDF::Reader.new(StringIO.new(@pdf_bytes))
    reader.pages.each_with_index do |page, idx|
      annots = Array(page.attributes[:Annots]).map { |a| reader.objects.deref(a) }.select { |a| a.is_a?(Hash) }
      next if annots.empty?
      runs = nil
      annots.each do |a|
        case a[:Subtype]
        when :Highlight
          color, kind = self.class.classify(Array(reader.objects.deref(a[:C])).map { |v| reader.objects.deref(v) })
          next unless color
          (@ignored += 1; next) if kind.nil?
          quads = Array(reader.objects.deref(a[:QuadPoints])).map { |v| reader.objects.deref(v).to_f }.each_slice(8).to_a
          runs ||= text_runs(page)
          text = text_under(runs, quads)
          @highlights << Highlight.new(page: idx + 1, color: color, kind: kind, text: text) if text.present?
        when :FreeText
          t = reader.objects.deref(a[:Contents]).to_s.strip
          @notes << { page: idx + 1, text: t } if t.present?
        end
      end
    end
    @scanned = true
    [ @highlights, @notes ]
  rescue PDF::Reader::MalformedPDFError, PDF::Reader::UnsupportedFeatureError, PDF::Reader::InvalidObjectError => e
    Rails.logger.warn("[Soumission] annotations illisibles : #{e.message}")
    @highlights, @notes, @ignored, @scanned = [], [], 0, true
    [ @highlights, @notes ]
  end

  def text_runs(page)
    rc = PDF::Reader::PageTextReceiver.new
    page.walk(rc)
    rc.runs
  end

  # Texte dont le centre tombe dans une des zones, du haut vers le bas puis de gauche à droite.
  def text_under(runs, quads)
    rects = quads.map { |q| xs = q.values_at(0, 2, 4, 6); ys = q.values_at(1, 3, 5, 7); [ xs.min, ys.min, xs.max, ys.max ] }
    hit = runs.select do |r|
      cx = r.x + r.width / 2.0
      cy = r.y + r.font_size / 3.0
      rects.any? { |x0, y0, x1, y1| cx >= x0 - 1 && cx <= x1 + 1 && cy >= y0 - 1 && cy <= y1 + 1 }
    end
    hit.sort_by { |r| [ -r.y.round, r.x ] }.chunk_while { |a, b| (a.y - b.y).abs < 2 }
       .map { |line| line.map(&:text).join(" ").squeeze(" ").strip }.join("\n")
  end
end
