require "test_helper"

class Api::VoiceControllerTest < ActionDispatch::IntegrationTest
  setup do
    post login_url, params: { email: users(:one).email, password: "password123" }
    @key = ENV.delete("ANTHROPIC_API_KEY")
  end

  teardown { ENV["ANTHROPIC_API_KEY"] = @key if @key }

  test "réservé à l'environnement Développement" do
    post "/api/voice/interpret", params: { text: "cherche tuyau pvc 125" }, as: :json
    assert_response :forbidden
  end

  test "scénario complet sans clé API : analyseur à mots clefs" do
    post api_test_profile_url, params: { profile: "Développement" }
    post "/api/voice/interpret", params: { text: "Cherche tuyau PVC 125, prends la référence Canplast, ajoute au panier, mets 30 m en quantité, code postal 1227, ajoute l'option grue, valide le panier" }, as: :json
    assert_response :success
    d = JSON.parse(response.body)
    assert_equal false, d["brain"]
    assert_equal %w[search pick add_to_cart set_quantity set_zip set_option validate_cart], d["actions"].map { |a| a["type"] }
    assert_equal "tuyau pvc 125", d["actions"][0]["query"]
    assert_equal "canplast", d["actions"][1]["supplier"]
    assert_equal 30.0, d["actions"][3]["value"]
    assert_equal "1227", d["actions"][4]["zip"]
    assert_equal "crane", d["actions"][5]["option"]
    assert_equal true, d["actions"][5]["enabled"]
  end

  test "sans grue, oui/non, rang" do
    assert_equal [ { "type" => "set_option", "option" => "crane", "enabled" => false } ], VoiceAssistant.rule_based("sans grue")
    assert_equal [ { "type" => "confirm_yes" } ], VoiceAssistant.rule_based("oui")
    assert_equal [ { "type" => "pick", "index" => 2 } ], VoiceAssistant.rule_based("prends le deuxième")
  end

  test "fonctionne pour tout fournisseur du catalogue, pas seulement Canplast" do
    out = VoiceAssistant.rule_based("cherche treillis, prends la référence HG Commerciale, ajoute au panier, mets 12 pièces")
    assert_equal %w[search pick add_to_cart set_quantity], out.map { |a| a["type"] }
    assert_equal "hg commerciale", out[1]["supplier"]
    assert_equal "leuba hiag", VoiceAssistant.rule_based("prends celui de Leuba HIAG")[0]["supplier"]
    assert_equal "tuyau beton", VoiceAssistant.rule_based("cherche 20 tuyau béton")[0]["query"]
  end

  test "aucune action ne peut envoyer la commande" do
    assert_empty VoiceAssistant.rule_based("envoie la commande au fournisseur")
    assert_empty VoiceAssistant.sanitize([ { "type" => "send_order" }, { "type" => "set_quantity", "value" => -3 } ])
  end

  test "sanitize borne les champs" do
    out = VoiceAssistant.sanitize([ { "type" => "set_zip", "zip" => "12a" }, { "type" => "set_zip", "zip" => "1227" }, { "type" => "set_option", "option" => "x" } ])
    assert_equal [ { "type" => "set_zip", "zip" => "1227" } ], out
  end

  test "phrase vide refusée" do
    post api_test_profile_url, params: { profile: "Développement" }
    post "/api/voice/interpret", params: { text: " " }, as: :json
    assert_response :unprocessable_entity
  end
end
