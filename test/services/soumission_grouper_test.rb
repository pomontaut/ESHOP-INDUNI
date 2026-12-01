require "test_helper"

class SoumissionGrouperTest < ActiveSupport::TestCase
  def it(pos, des, page, qty) = { pos: pos, designation: des, page: page, quantity: qty, unit: "kg", chapter: "", highlight: "jaune" }

  test "lots d'armature de pages différentes mis les uns après les autres, sans fusion" do
    items = [
      it("3.1.1.4", "Acier B500B droites ou façonnées", 18, 220),
      it("3.2.1.5", "Isolant sous radier Swisspor XPS 500", 18, 54),
      it("4.1.1.2", "Acier B500B droites ou façonnées", 31, 900),
      it("5.1.1.1", "Treillis d'armature", 40, 120)
    ]
    out = SoumissionGrouper.call(items)
    assert_equal 4, out.size
    assert_equal %w[3.1.1.4 4.1.1.2 5.1.1.1 3.2.1.5], out.map { |x| x[:pos] }
    assert_equal [ "Armatures" ] * 3 + [ "Isolation" ], out.map { |x| x[:group] }
    assert_equal [ 220, 900, 120, 54 ], out.map { |x| x[:quantity] }
  end
end
