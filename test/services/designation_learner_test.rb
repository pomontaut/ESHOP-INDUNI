require "test_helper"

class DesignationLearnerTest < ActiveSupport::TestCase
  def prop(ref, design, proposed: design)
    NomenclatureProposal.create!(supplier_name: "HG COMMERCIALE", supplier_reference: ref, supplier_designation: design,
                                 induni_designation: design, proposed_designation: proposed)
  end

  test "la correction d'un article validé est appliquée aux articles similaires pas encore validés" do
    done = prop("1", "TUBE PVC SN4 D110 L5.00m")
    a = prop("2", "TUBE PVC SN4 D125 L5.00m")
    b = prop("3", "TUBE PVC SN4 D160 L2.00m")
    other = prop("4", "COUDE PVC D110 87deg")        # structure différente
    edited = prop("5", "TUBE PVC SN4 D200 L5.00m", proposed: "TUBE PVC SN4 D200 L5.00m")
    edited.update_columns(induni_designation: "TUBE PVC SN4 D200 CORRIGE A LA MAIN") # corrigé à la main : intouchable
    validated = prop("6", "TUBE PVC SN4 D315 L5.00m")
    validated.update_columns(status: "validated")

    updated = NomenclatureAgent::DesignationLearner.propagate!(done, before: "TUBE PVC SN4 D110 L5.00m", after: "TUBE PVC SN4 D110 L5.00m MANCHONNE")

    assert_equal [ a.id, b.id ].sort, updated.map(&:id).sort
    assert_equal "TUBE PVC SN4 D125 L5.00m MANCHONNE", a.reload.induni_designation
    assert_equal "TUBE PVC SN4 D160 L2.00m MANCHONNE", b.reload.induni_designation
    assert_equal "COUDE PVC D110 87deg", other.reload.induni_designation
    assert_equal "TUBE PVC SN4 D200 CORRIGE A LA MAIN", edited.reload.induni_designation
    assert_equal "TUBE PVC SN4 D315 L5.00m", validated.reload.induni_designation
  end

  test "un nombre de l'article validé repris dans un mot ajouté devient celui de l'article similaire" do
    done = prop("1", "TUBE PVC SN4 D110 L5.00m")
    a = prop("2", "TUBE PVC SN4 D125 L5.00m")
    NomenclatureAgent::DesignationLearner.propagate!(done, before: "TUBE PVC SN4 D110 L5.00m", after: "TUBE PVC SN4 D110 L5.00m DN110")
    assert_equal "TUBE PVC SN4 D125 L5.00m DN125", a.reload.induni_designation
  end

  test "sans correction rien n'est propagé" do
    done = prop("1", "TUBE PVC SN4 D110 L5.00m")
    a = prop("2", "TUBE PVC SN4 D125 L5.00m")
    assert_empty NomenclatureAgent::DesignationLearner.propagate!(done, before: "TUBE PVC SN4 D110 L5.00m", after: "TUBE PVC SN4 D110 L5.00m")
    assert_equal "TUBE PVC SN4 D125 L5.00m", a.reload.induni_designation
  end
end
