require "test_helper"

class CatalogSeedTaskTest < ActiveSupport::TestCase
  setup do
    Rails.application.load_tasks unless Rake::Task.task_defined?("catalog:seed")
  end

  test "catalog:seed preserves manually-added products for full-refresh suppliers" do
    run_seed

    hgc = Supplier.find_by!(name: "HG COMMERCIALE")
    manual = Product.create!(
      supplier: hgc, reference: "TEST-MANUAL-999", name: "Article ajouté manuellement",
      unit_price: 1.0, famille: "Article générique", sous_famille: "Devis import",
      manually_added: true
    )

    run_seed

    assert Product.exists?(manual.id), "a manually_added product must survive catalog:seed's full refresh"
  ensure
    Product.where(reference: "TEST-MANUAL-999").delete_all
  end

  test "catalog:seed still discontinues real (non-manually-added) products missing from the JSON" do
    run_seed

    hgc = Supplier.find_by!(name: "HG COMMERCIALE")
    orphan = Product.create!(
      supplier: hgc, reference: "TEST-ORPHAN-999", name: "Article discontinué",
      unit_price: 1.0, famille: "Test", manually_added: false
    )

    run_seed

    assert_not Product.exists?(orphan.id), "non-manually-added products missing from the JSON must still be cleaned up"
  ensure
    Product.where(reference: "TEST-ORPHAN-999").delete_all
  end

  test "catalog:seed keeps a discontinued product still referenced by an order line" do
    run_seed

    hgc = Supplier.find_by!(name: "HG COMMERCIALE")
    ordered = Product.create!(
      supplier: hgc, reference: "TEST-ORDERED-999", name: "Article commandé puis discontinué",
      unit_price: 1.0, famille: "Test", manually_added: false
    )
    order = Order.create!(supplier: hgc, number: "TEST-999")
    OrderLine.create!(order: order, product: ordered, quantity: 1, unit_price: 1.0)

    run_seed

    assert Product.exists?(ordered.id), "a product referenced by an order_line must survive catalog:seed's full refresh"
  ensure
    order&.destroy
    Product.where(reference: "TEST-ORDERED-999").delete_all
  end

  test "catalog:seed corrects a Sika supplier auto-created without confidential_pricing" do
    # Reproduces the real production leak: Api::OrdersController#create's
    # find_or_create_by! can auto-vivify a bare "Sika" supplier (no
    # confidential_pricing) before this seed ever runs — after which the
    # required_suppliers loop's `if supplier.new_record?` guard permanently
    # skips it, since it already exists. Real Sika bons de commande went out
    # with the net price shown in clear because of exactly this.
    Supplier.where(name: "Sika").delete_all
    Supplier.create!(name: "Sika", confidential_pricing: false)

    run_seed

    assert Supplier.find_by!(name: "Sika").confidential_pricing?,
      "an already-existing Sika supplier must be corrected to confidential_pricing: true, not left as-is"
  end

  test "catalog:seed sets magasin@induni.ch for Dépôt INDUNI suppliers still without an e-mail" do
    [ "EFCO", "HILTI", "Matériel Induni" ].each do |name|
      Supplier.where(name: name).delete_all
      Supplier.create!(name: name)
    end

    run_seed

    [ "EFCO", "HILTI", "Matériel Induni" ].each do |name|
      assert_equal "magasin@induni.ch", Supplier.find_by!(name: name).email,
        "#{name} must default to the internal magasin e-mail, not an external supplier address"
    end
  end

  test "catalog:seed never overwrites a Dépôt INDUNI supplier's e-mail once an admin has customized it" do
    efco = Supplier.where(name: "EFCO").first_or_create!
    efco.update!(email: "admin-override@induni.ch")

    run_seed

    assert_equal "admin-override@induni.ch", efco.reload.email,
      "an e-mail already set by an admin must never be silently overwritten"
  end

  test "catalog:seed mirrors Leuba HIAG's Bois & Coffrage references at HG COMMERCIALE" do
    run_seed

    leuba = Product.joins(:supplier).where(suppliers: { name: "Leuba HIAG" }, famille: "Bois & Coffrage").pluck(:reference)
    hgc   = Product.joins(:supplier).where(suppliers: { name: "HG COMMERCIALE" }, famille: "Bois & Coffrage").pluck(:reference)
    assert leuba.any?
    assert hgc.any?
    # Copie initiale (migration), puis HGC a son propre tarif (sans les planches 4 m ni certains OSB de Leuba) :
    # une référence présente chez les deux reste classée dans la même famille « Bois & Coffrage ».
    leuba_all = Product.joins(:supplier).where(suppliers: { name: "Leuba HIAG" }).pluck(:reference)
    hgc_elsewhere = Product.joins(:supplier).where(suppliers: { name: "HG COMMERCIALE" }).where.not(famille: "Bois & Coffrage").pluck(:reference)
    assert_empty hgc_elsewhere & (leuba - hgc)
  end

  test "catalog:seed no longer carries filmed panels, 50x300x4000 planks or non-protection wood accessories" do
    run_seed

    wood = Product.joins(:supplier).where(suppliers: { name: [ "Leuba HIAG", "HG COMMERCIALE" ] })
    assert_empty wood.where(sous_famille: "Panneaux filmés").pluck(:reference)
    assert_empty wood.where("products.name LIKE ?", "%Carrelets / planches de coffrage 50x300x4000%").pluck(:reference)
    assert_equal [ "104629", "104662" ], wood.where(famille: "Bois & Coffrage", sous_famille: "Accessoires").distinct.pluck(:reference).sort
  end

  private

  def run_seed
    Rake::Task["catalog:seed"].reenable
    Rake::Task["catalog:seed"].invoke
  end
end
