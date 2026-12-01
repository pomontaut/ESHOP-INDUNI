require "test_helper"

class SoumissionExtractorServiceTest < ActiveSupport::TestCase
  def parse(raw) = SoumissionExtractorService.new("x").send(:parse, raw)
  ITEM = '{"pos":"1","designation":"Tuyau","quantity":1,"unit":"ml","cfc":"","chapter":"","highlight":"jaune"}'

  test "JSON valide, avec ou sans balises" do
    assert_equal 1, parse(%({"items":[#{ITEM}]})).size
    assert_equal 1, parse("```json\n{\"items\":[#{ITEM}]}\n```").size
  end

  test "réponse coupée : garde les positions complètes" do
    svc = SoumissionExtractorService.new("x")
    items = svc.send(:parse, %({"items":[#{ITEM},#{ITEM},{"pos":"3","designa))
    assert_equal 2, items.size
    assert svc.truncated
  end

  test "réponse inutilisable : erreur claire" do
    assert_raises(SoumissionExtractorService::ExtractionError) { parse("n'importe quoi") }
  end

  test "classement des couleurs de surlignage" do
    c = ->(rgb) { SoumissionHighlights.classify(rgb) }
    assert_equal %w[jaune jaune], c.([ 1, 1, 0 ])
    assert_equal %w[orange autre], c.([ 1, 0.68, 0.36 ])
    assert_equal %w[rose autre], c.([ 1, 0.89, 0.88 ])
    [ [ 0.75, 1, 1 ], [ 0.6, 0.98, 0.6 ], [ 0.69, 0.93, 0.93 ] ].each { |ign| assert_nil c.(ign).last, "#{ign} doit être ignoré" }
  end

  test "le prompt reprend la liste des surlignages retenus" do
    h = SoumissionHighlights::Highlight.new(page: 18, color: "jaune", kind: "jaune", text: "3.1.1.4 - Acier B500B")
    txt = SoumissionExtractorService.new("x").send(:prompt, [ h ], [ { page: 48, text: "Fourniture BPE" } ])
    assert_includes txt, "[page 18 | jaune] 3.1.1.4 - Acier B500B"
    assert_includes txt, "Fourniture BPE"
    assert_includes txt, "cyan clair, vert et turquoise"
  end
end
