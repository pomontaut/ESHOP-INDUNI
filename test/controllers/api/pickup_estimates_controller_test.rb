require "test_helper"

class Api::PickupEstimatesControllerTest < ActionDispatch::IntegrationTest
  setup do
    post login_url, params: { email: users(:one).email, password: "password123" }
    @supplier = Supplier.create!(name: "Fourn Enlev", email: "a@x.ch", depot_address: "Rue du Dépôt 1, 1200 Genève")
    @chantier = Chantier.create!(nom: "Chantier Test Enlev", adresse: "Rue du Chantier 5", npa: "1227", ville: "Carouge")
    @geo = { "Rue du Dépôt 1, 1200 Genève" => [ 46.20, 6.14 ], "Rue du Chantier 5, 1227 Carouge" => [ 46.18, 6.14 ] }
    geo = @geo
    PickupEstimate.singleton_class.alias_method :orig_geocode, :geocode
    PickupEstimate.define_singleton_method(:geocode) { |a| geo[a] }
  end

  teardown do
    PickupEstimate.singleton_class.alias_method :geocode, :orig_geocode
  end

  test "réservé à l'environnement Développement" do
    get "/api/pickup_estimate", params: { supplier: @supplier.name, chantier: @chantier.nom }
    assert_response :forbidden
  end

  test "estimation sans clé : aller + 15 min + retour" do
    post api_test_profile_url, params: { profile: "Développement" }
    ENV.delete("GOOGLE_MAPS_API_KEY")
    get "/api/pickup_estimate", params: { supplier: @supplier.name, chantier: @chantier.nom }
    assert_response :success
    d = JSON.parse(response.body)
    assert_equal "estimation", d["source"]
    assert_equal 15, d["chargement_min"]
    assert_equal d["aller_min"] + d["retour_min"] + 15, d["total_min"]
    assert_operator d["aller_min"], :>, 0
  end

  test "sans dépôt saisi, l'adresse du fournisseur sert de référence" do
    post api_test_profile_url, params: { profile: "Développement" }
    @supplier.update!(depot_address: nil, address: "Rue du Dépôt 1", postal_code: "1200", city: "Genève")
    ENV.delete("GOOGLE_MAPS_API_KEY")
    get "/api/pickup_estimate", params: { supplier: @supplier.name, chantier: @chantier.nom }
    assert_response :success
    assert_equal "Rue du Dépôt 1, 1200 Genève", JSON.parse(response.body)["depot_address"]
  end

  test "ni dépôt ni adresse fournisseur = erreur claire" do
    post api_test_profile_url, params: { profile: "Développement" }
    @supplier.update!(depot_address: nil, address: nil, postal_code: nil, city: nil)
    get "/api/pickup_estimate", params: { supplier: @supplier.name, chantier: @chantier.nom }
    assert_response :unprocessable_entity
    assert_match(/dépôt/, JSON.parse(response.body)["error"])
  end

  test "trafic Google : durées de l'API, retour prévu après le chargement" do
    post api_test_profile_url, params: { profile: "Développement" }
    ENV["GOOGLE_MAPS_API_KEY"] = "k"
    calls = []
    PickupEstimate.singleton_class.alias_method :orig_drive, :drive_seconds
    PickupEstimate.define_singleton_method(:drive_seconds) { |from, to, at| calls << at; calls.size == 1 ? [ 1200, 15_400 ] : [ 1500, 15_400 ] }
    get "/api/pickup_estimate", params: { supplier: @supplier.name, chantier: @chantier.nom }
    d = JSON.parse(response.body)
    assert_equal "google_traffic", d["source"]
    assert_equal [ 20, 25, 60 ], [ d["aller_min"], d["retour_min"], d["total_min"] ]
    assert_in_delta 35 * 60, calls[1] - calls[0], 2
    assert_equal 15.4, d["distance_km"]
    assert_equal "Rue du Dépôt 1, 1200 Genève", d["depot_address"]
    assert_equal "Rue du Chantier 5, 1227 Carouge", d["chantier_address"]
  ensure
    ENV.delete("GOOGLE_MAPS_API_KEY")
    PickupEstimate.singleton_class.alias_method :drive_seconds, :orig_drive
  end
end
