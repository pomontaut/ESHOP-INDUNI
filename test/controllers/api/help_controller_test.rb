require "test_helper"

class Api::HelpControllerTest < ActionDispatch::IntegrationTest
  setup do
    post login_url, params: { email: users(:one).email, password: "password123" }
    @key = ENV.delete("ANTHROPIC_API_KEY")
    ActionMailer::Base.deliveries.clear
  end

  teardown { ENV["ANTHROPIC_API_KEY"] = @key if @key }

  test "ouvert à tout utilisateur connecté, pas aux anonymes" do
    delete logout_url
    post "/api/help/chat", params: { message: "bonjour" }, as: :json
    assert_includes [ 302, 401 ], response.status
    post login_url, params: { email: users(:two).email, password: "password123" }
    post "/api/help/chat", params: { message: "Comment ajouter un article au panier ?" }, as: :json
    assert_response :success
  end

  test "sans clé API : repli sur la base de connaissances" do
    post "/api/help/chat", params: { message: "Comment passer en enlèvement au dépôt ?" }, as: :json
    assert_response :success
    d = JSON.parse(response.body)
    assert_match(/Enlèvement/i, d["reply"])
    assert_equal false, d["brain"]
  end

  test "question hors base : propose le support, sans inventer" do
    post "/api/help/chat", params: { message: "zzzxqv wwwyyy" }, as: :json
    assert_match(/support/i, JSON.parse(response.body)["reply"])
  end

  test "message vide refusé" do
    post "/api/help/chat", params: { message: "  " }, as: :json
    assert_response :unprocessable_entity
  end

  test "ticket support : e-mail avec la conversation, reply-to = l'utilisateur" do
    post "/api/help/ticket", params: { summary: "Panier bloqué", details: "Erreur au clic", screen: "panier",
                                       history: [ { role: "user", content: "Mon panier ne s'ouvre pas" }, { role: "assistant", content: "Rechargez la page." } ] }, as: :json
    assert_response :success
    mail = ActionMailer::Base.deliveries.last
    assert_equal [ HelpAssistant.support_email ], mail.to
    assert_equal [ users(:one).email ], mail.reply_to
    assert_match(/Panier bloqué/, mail.subject)
    assert_match(/Mon panier ne s'ouvre pas/, mail.body.to_s)
  end

  test "avec clé API : l'outil create_support_ticket envoie l'e-mail" do
    ENV["ANTHROPIC_API_KEY"] = "k"
    Block = Struct.new(:type, :text, :id, :name, :input) unless defined?(Block)
    calls = 0
    fake = Object.new
    fake.define_singleton_method(:messages) do
      m = Object.new
      m.define_singleton_method(:create) do |**|
        calls += 1
        content = calls == 1 ? [ Block.new("tool_use", nil, "t1", "create_support_ticket", { "summary" => "Bug panier", "details" => "d" }) ] : [ Block.new("text", "Transmis au support.", nil, nil, nil) ]
        Struct.new(:content).new(content)
      end
      m
    end
    res = HelpAssistant.new(users(:one), screen: "panier", client: fake).reply("Envoyez ceci au support", history: [])
    assert_equal "Transmis au support.", res.reply
    assert res.ticket_sent
    assert_match(/Bug panier/, ActionMailer::Base.deliveries.last.subject)
  end
end
