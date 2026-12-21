require "test_helper"

class Api::NomenclatureInduniControllerTest < ActionDispatch::IntegrationTest
  setup do
    @supplier = Supplier.create!(name: "HG COMMERCIALE")
    Product.create!(supplier: @supplier, reference: "100096949", name: "Carrelet", unit_price: 1, unite: "m3")
    NomenclatureEntry.create!(induni_reference: "340200001", supplier_name: "HG COMMERCIALE", supplier_reference: "100096949",
                              induni_designation: "Carrelets 80/120 400cm", price_unit: "m3",
                              search_keywords: "carrelet ; lambourde")
    NomenclatureEntry.create!(induni_reference: "340200001", supplier_name: "Leuba HIAG", supplier_reference: "127466")
  end

  test "admin lists the library with catalog presence and no price" do
    post login_url, params: { email: users(:one).email, password: "password123" }

    get api_nomenclature_induni_url
    assert_response :success
    rows = JSON.parse(response.body)
    assert_equal 2, rows.size
    assert_equal true,  rows.find { |r| r["supplierReference"] == "100096949" }["inCatalog"]
    assert_equal false, rows.find { |r| r["supplierReference"] == "127466" }["inCatalog"]
    assert_equal "carrelet ; lambourde", rows.find { |r| r["supplierReference"] == "100096949" }["searchKeywords"]
    assert rows.none? { |r| r.key?("prix") }
  end

  test "non-admin gets 403" do
    post login_url, params: { email: users(:two).email, password: "password123" }

    get api_nomenclature_induni_url
    assert_response :forbidden
  end

  test "seed drops lines that are no longer in the JSON (renumbered library)" do
    NomenclatureEntry.create!(induni_reference: "999999999", supplier_name: "HG COMMERCIALE", supplier_reference: "OLD")
    NomenclatureEntry.seed_from_json!
    assert_nil NomenclatureEntry.find_by(supplier_reference: "OLD")
    assert NomenclatureEntry.where.not(search_keywords: [ nil, "" ]).exists?
  end

  test "seed is idempotent" do
    NomenclatureEntry.delete_all
    first = NomenclatureEntry.seed_from_json!
    assert_equal first, NomenclatureEntry.seed_from_json!
    assert_operator first, :>=, 900
  end

  # --- Agent « Nomenclature articles INDUNI » ---

  def login_admin
    post login_url, params: { email: users(:one).email, password: "password123" }
  end

  test "catalogs lists only catalogs not entirely processed" do
    login_admin
    Product.create!(supplier: @supplier, reference: "100000044", name: "Optimo 4 CEM II 25kg", unit_price: 9, unite: "SAC")
    done = Supplier.create!(name: "Leuba HIAG")
    Product.create!(supplier: done, reference: "127466", name: "Carrelet 80x120x4000", unit_price: 1, unite: "m3")

    get api_nomenclature_induni_catalogs_url
    assert_response :success
    names = JSON.parse(response.body).map { |c| c["name"] }
    assert_includes names, "HG COMMERCIALE"        # 100000044 pas encore numéroté
    assert_not_includes names, "Leuba HIAG"        # tous ses articles ont une référence INDUNI
  end

  test "proposals come from the HGC workbook, validation numbers FF SS NNNNN and is idempotent per article" do
    login_admin
    Product.create!(supplier: @supplier, reference: "100000044", name: "Optimo 4 CEM II 25kg", unit_price: 9, unite: "SAC")

    get api_nomenclature_induni_proposals_url, params: { supplier: "HG COMMERCIALE" }
    assert_response :success
    item = JSON.parse(response.body)["items"].find { |i| i["supplierReference"] == "100000044" }
    assert_equal "31100", item["nCompta"]
    assert_equal "BETON CENTRALES CHANTIERS", item["segmentation1"]
    assert_equal "Ciment CEM II / A-LL 42.5 N", item["segmentation4"]
    assert item["classified"]
    assert_match(/\A[A-Z0-9 .\/-]+\z/, item["induniDesignation"]) # majuscules, sans accent
    assert_not_includes item.to_json, "prix"

    post api_nomenclature_induni_validate_proposal_url(item["id"]), params: { induniDesignation: "ciment CEM II/A-LL 42.5 N" }, as: :json
    assert_response :success
    ref = JSON.parse(response.body)["induniReference"]
    assert_match(/\A31\d{7}\z/, ref)
    entry = NomenclatureEntry.find_by(supplier_reference: "100000044")
    assert_equal "agent", entry.source
    assert_equal "CIMENT CEM II/A-LL 42.5 N", entry.induni_designation
    assert_equal "Ciment CEM II / A-LL 42.5 N", entry.segmentation4

    # plus dans les propositions à traiter ; deuxième article de la même sous-famille = numéro suivant
    get api_nomenclature_induni_proposals_url, params: { supplier: "HG COMMERCIALE" }
    assert_nil JSON.parse(response.body)["items"].find { |i| i["supplierReference"] == "100000044" }
  end

  test "an unclassified proposal cannot be validated, reclassify proposes ABACUS lines, picking one classifies it" do
    login_admin
    Product.create!(supplier: @supplier, reference: "100031524", name: "Foamglas panneau isolation T4+ 50mm", unit_price: 9, unite: "PAQ")

    get api_nomenclature_induni_proposals_url, params: { supplier: "HG COMMERCIALE" }
    item = JSON.parse(response.body)["items"].find { |i| i["supplierReference"] == "100031524" }
    assert_equal false, item["classified"]
    post api_nomenclature_induni_validate_proposal_url(item["id"]), as: :json
    assert_response :unprocessable_entity

    post api_nomenclature_induni_reclassify_url(item["id"]), params: { hint: "isolant laine de pierre" }, as: :json
    cand = JSON.parse(response.body)["candidates"]
    assert cand.any?
    pick = cand.first
    patch api_nomenclature_induni_update_proposal_url(item["id"]),
          params: pick.slice("nCompta", "segmentation1", "segmentation2", "segmentation3", "segmentation4"), as: :json
    assert_response :success
    assert_equal true, JSON.parse(response.body)["classified"]
  end

  test "an equivalent already numbered is proposed and its INDUNI reference can be reused" do
    login_admin
    other = Supplier.create!(name: "Canplast")
    Product.create!(supplier: other, reference: "C-1", name: "Tube PVC D110 L5m", unit_price: 1, unite: "ml", equivalence_key: "tube-pvc-110")
    Product.create!(supplier: @supplier, reference: "100000999", name: "Tube PVC D110 L5m", unit_price: 1, unite: "ml", equivalence_key: "tube-pvc-110")
    NomenclatureEntry.create!(induni_reference: "381100001", supplier_name: "Canplast", supplier_reference: "C-1")

    get api_nomenclature_induni_proposals_url, params: { supplier: "HG COMMERCIALE" }
    item = JSON.parse(response.body)["items"].find { |i| i["supplierReference"] == "100000999" }
    assert_equal "ÉQUIVALENT", item["equivalences"].first["verdict"]
    assert_equal "381100001", item["suggestedReuse"]
  end

  test "admin-validated lines survive the seed resync" do
    NomenclatureEntry.create!(induni_reference: "310400099", supplier_name: "HG COMMERCIALE", supplier_reference: "X-AGENT", source: "agent")
    NomenclatureEntry.seed_from_json!
    assert NomenclatureEntry.exists?(supplier_reference: "X-AGENT")
  end

  test "agent endpoints are admin only" do
    post login_url, params: { email: users(:two).email, password: "password123" }
    get api_nomenclature_induni_catalogs_url
    assert_response :forbidden
  end

  test "designation rules: uppercase, no accent, no packaging, units glued, D prefix" do
    d = NomenclatureAgent::Designation
    assert_equal "TUBE PVC D110 SN4 L5.00m", d.normalize("Tube PVC Ø 110 mm SN4 L=5,00 m").first
    assert_equal "CIMENT CEM II/A-LL 42.5 N", d.normalize("Ciment CEM II/A-LL 42.5 N en sac 25 kg").first
    assert d.normalize("X" * 61).last.any? { |w| w.include?("max 60") }
  end

  test "same-catalog equivalents share one planned INDUNI reference, shown in full" do
    login_admin
    Product.create!(supplier: @supplier, reference: "100000044", name: "Optimo 4 CEM II/B-M 42.5 N-AZ 25kg", unit_price: 9, unite: "SAC")
    Product.create!(supplier: @supplier, reference: "100000204", name: "Vigier ciment CEM II A-LL 42.5N 25kg", unit_price: 9, unite: "SAC")

    get api_nomenclature_induni_proposals_url, params: { supplier: "HG COMMERCIALE" }
    items = JSON.parse(response.body)["items"]
    a = items.find { |i| i["supplierReference"] == "100000044" }
    b = items.find { |i| i["supplierReference"] == "100000204" }
    assert_equal a["induniDesignation"], b["induniDesignation"]
    assert_match(/\A\d{9}\z/, a["plannedReference"])
    assert_equal a["plannedReference"], b["plannedReference"]
    assert a["equivalences"].any? { |e| e["sameCatalog"] && e["reference"] == "100000204" }

    # la validation reprend le n° prévu, le 2e article du groupe obtient le même n°
    post api_nomenclature_induni_validate_proposal_url(a["id"]), as: :json
    assert_equal a["plannedReference"], JSON.parse(response.body)["induniReference"]
    post api_nomenclature_induni_validate_proposal_url(b["id"]), as: :json
    assert_equal a["plannedReference"], JSON.parse(response.body)["induniReference"]
  end

  test "equivalences are free: remove a suggestion, add any article by hand" do
    login_admin
    other = Supplier.create!(name: "Canplast")
    Product.create!(supplier: other, reference: "C-9", name: "Ciment special 25kg", unit_price: 1, unite: "SAC")
    NomenclatureEntry.create!(induni_reference: "310400777", supplier_name: "Canplast", supplier_reference: "C-9")
    Product.create!(supplier: @supplier, reference: "100000044", name: "Optimo 4 CEM II/B-M 42.5 N-AZ 25kg", unit_price: 9, unite: "SAC")
    Product.create!(supplier: @supplier, reference: "100000204", name: "Vigier ciment CEM II A-LL 42.5N 25kg", unit_price: 9, unite: "SAC")
    find = ->(ref) { JSON.parse(response.body)["items"].find { |i| i["supplierReference"] == ref } }

    get api_nomenclature_induni_proposals_url, params: { supplier: "HG COMMERCIALE" }
    a = find.("100000044"); b = find.("100000204")
    shared = a["plannedReference"]
    assert_equal shared, b["plannedReference"]

    # 1) retirer la suggestion « même catalogue » : l'article sort du groupe et reçoit son propre n°
    post api_nomenclature_induni_equivalence_url(a["id"]), params: { act: "remove", supplier: "HG COMMERCIALE", reference: "100000204" }, as: :json
    assert_response :success
    get api_nomenclature_induni_proposals_url, params: { supplier: "HG COMMERCIALE" }
    a2 = find.("100000044")
    assert a2["equivalences"].none? { |e| e["reference"] == "100000204" }
    assert_not_equal find.("100000204")["plannedReference"], a2["plannedReference"]

    # 2) lier à la main un article d'un autre catalogue déjà numéroté : sa référence est reprise
    get api_nomenclature_induni_products_url, params: { q: "C-9" }
    assert_equal "310400777", JSON.parse(response.body).first["induniReference"]
    post api_nomenclature_induni_equivalence_url(a["id"]), params: { act: "add", supplier: "Canplast", reference: "C-9" }, as: :json
    get api_nomenclature_induni_proposals_url, params: { supplier: "HG COMMERCIALE" }
    a3 = find.("100000044")
    assert_equal "310400777", a3["plannedReference"]
    assert a3["equivalences"].any? { |e| e["manual"] && e["reference"] == "C-9" }
  end
  test "tree and filtered proposals only cover articles visible on the e-shop" do
    post login_url, params: { email: users(:one).email, password: "password123" }
    other = Supplier.create!(name: "Canplast")
    Product.create!(supplier: @supplier, reference: "V-1", name: "Mortier A", unit_price: 1, unite: "SAC", famille: "Ciments", sous_famille: "Mortiers")
    Product.create!(supplier: @supplier, reference: "V-2", name: "Ciment B", unit_price: 1, unite: "SAC", famille: "Ciments", sous_famille: "Ciments en sac")
    Product.create!(supplier: @supplier, reference: "HORS", name: "Sans famille", unit_price: 1, unite: "PCE")
    Product.create!(supplier: other, reference: "C-1", name: "Mortier C", unit_price: 1, unite: "SAC", famille: "Ciments", sous_famille: "Mortiers")

    get api_nomenclature_induni_tree_url
    assert_response :success
    rows = JSON.parse(response.body)
    assert_equal 3, rows.sum { |r| r[4] }
    assert rows.none? { |r| r[1].blank? }

    get api_nomenclature_induni_proposals_url, params: { suppliers: [ "HG COMMERCIALE", "Canplast" ], famille: "Ciments", sous_famille: "Mortiers" }
    assert_response :success
    refs = JSON.parse(response.body)["items"].map { |i| i["supplierReference"] }
    assert_equal %w[C-1 V-1], refs.sort
  end
end
