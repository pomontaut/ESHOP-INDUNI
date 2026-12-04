require "test_helper"

class Api::OrdersControllerTest < ActionDispatch::IntegrationTest
  setup do
    post login_url, params: { email: users(:one).email, password: "password123" }
  end

  test "preview_pdf converts an HTML bon de commande into a real PDF" do
    html = "<html><body><h1>Bon de commande BC-123456</h1></body></html>"
    post preview_pdf_api_orders_url, params: { html: html, filename: "BC-123456_bon_de_commande" }

    assert_response :success
    assert_equal "application/pdf", response.media_type
    assert response.body.start_with?("%PDF"), "response body must be a real PDF"
  end

  test "preview_pdf rejects an empty html body" do
    post preview_pdf_api_orders_url, params: { html: "" }
    assert_response :unprocessable_entity
  end

  test "preview_pdf requires authentication" do
    delete logout_url
    post preview_pdf_api_orders_url, params: { html: "<html></html>" }
    assert_response :unauthorized
  end

  test "next_number previews the number the next order will get" do
    get next_number_api_orders_url
    assert_response :success
    predicted = JSON.parse(response.body)["number"]
    assert_match(/\AESHOP_INDUNI_\d+\z/, predicted)

    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC Test Fixture",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 10.0 } ]
    }
    assert_equal predicted, JSON.parse(response.body)["order_number"]
  end

  test "create persists the delivery contact, phone, address and conducteur de travaux" do
    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC Test Fixture",
      contact: "PESSOA FRANCISCO Joni", phone: "+41765686536",
      adresse: "Chemin des Rouettes 30\n1214 Vernier", conducteur: "Paul Dupont",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 10.0 } ]
    }
    assert_response :success

    order = Order.order(:id).last
    assert_equal "PESSOA FRANCISCO Joni", order.contact
    assert_equal "+41765686536", order.phone
    assert_equal "Chemin des Rouettes 30\n1214 Vernier", order.delivery_address
    assert_equal "Paul Dupont", order.conducteur_travaux
  end

  test "create uses a custom subject and body when provided" do
    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC Test Fixture",
      subject: "Titre personnalisé", body: "Corps personnalisé du message.",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 10.0 } ]
    }
    assert_response :success

    mail = ActionMailer::Base.deliveries.last
    assert_equal "Titre personnalisé", mail.subject
    body = mail.text_part ? mail.text_part.body.to_s : mail.body.to_s
    assert_match(/Corps personnalisé du message\./, body)
    assert_no_match(/RÉSUMÉ DE LA COMMANDE/, body)
  end

  test "create sends the order to an overridden recipient and cc when provided" do
    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC Test Fixture",
      to: "verifie@induni.ch", cc: "technicien@induni.ch, invalide-sans-arobase",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 10.0 } ]
    }

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal "verifie@induni.ch", body["supplier_email"]

    mail = ActionMailer::Base.deliveries.last
    assert_equal [ "verifie@induni.ch" ], mail.to
    assert_includes mail.cc, "technicien@induni.ch", "the malformed cc entry must be dropped, not raise"
  end

  test "commande SGTT (hors transport de déchets) : EDAPHOS et lcaron@induni.ch toujours en copie, pas pour les autres" do
    Supplier.create!(name: "SGTT", email: "sgtt@x.ch")
    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "SGTT",
      items: [ { article: "SGTT-01", designation: "Aspiratrice", qty: 1, prix: 10.0 } ]
    }
    assert_response :success
    cc = ActionMailer::Base.deliveries.last.cc
    assert_includes cc, "environnement@edaphos.ch"
    assert_includes cc, "lcaron@induni.ch"

    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "SGTT",
      items: [ { article: "SGTT-02", designation: "Transport déchets", qty: 1, prix: 10.0 } ]
    }
    cc = ActionMailer::Base.deliveries.last.cc
    assert_not_includes cc, "lcaron@induni.ch"
    assert_not_includes cc, "environnement@edaphos.ch"

    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC Test Fixture",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 10.0 } ]
    }
    assert_not_includes ActionMailer::Base.deliveries.last.cc, "lcaron@induni.ch"
  end

  test "create always cc's the order's author, even with no cc provided, and requests a read receipt" do
    author = users(:one)

    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC Test Fixture",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 10.0 } ]
    }
    assert_response :success

    mail = ActionMailer::Base.deliveries.last
    assert_equal [ author.email ], mail.cc, "the author must always be cc'd, even with an empty cc field"
    assert_equal author.email, mail["Disposition-Notification-To"].to_s
    assert_equal author.email, mail["Return-Receipt-To"].to_s
  end

  test "create doesn't duplicate the author's address if they also typed it in cc" do
    author = users(:one)

    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC Test Fixture",
      cc: author.email,
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 10.0 } ]
    }
    assert_response :success

    mail = ActionMailer::Base.deliveries.last
    assert_equal [ author.email ], mail.cc
  end

  test "create corrects a stale ESHOP_NN number in a custom subject to the real order number" do
    # Simulates the frontend having pre-filled the subject from a next_number
    # preview that went stale because another order was created in between —
    # the attachment always uses the real, just-created order.number, so the
    # subject must never be allowed to disagree with it.
    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC Test Fixture",
      subject: "Commande ESHOP_9999",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 10.0 } ]
    }
    assert_response :success
    order_number = JSON.parse(response.body)["order_number"]

    mail = ActionMailer::Base.deliveries.last
    assert_equal "Commande #{order_number}", mail.subject
    assert_equal Order.find_by!(number: order_number).pdf_filename, mail.attachments.first.filename
    assert_includes mail.attachments.first.filename, order_number
  end

  test "create notifies admins with the diff when modifying a previous order" do
    original = orders(:one)
    admin = users(:one)
    assert admin.admin?, "fixture user :one must be an admin for this test to be meaningful"

    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: original.supplier.name,
      modifies_order_id: original.id,
      items: [
        { article: original.order_lines.first.product.reference, designation: "Article existant", qty: 3, prix: 9.99 },
        { article: "ART-99", designation: "Article ajouté", qty: 2, prix: 20.0 }
      ]
    }

    assert_response :success
    new_order = Order.order(:id).last
    assert_equal original.id, new_order.modifies_order_id

    notif = ActionMailer::Base.deliveries.find { |m| m.subject.include?(original.number) && m.subject.include?("modifiée") }
    assert notif, "an admin notification mail must be sent when modifies_order_id is provided"
    assert_includes notif.to, admin.email
    body = notif.text_part ? notif.text_part.body.to_s : notif.body.to_s
    assert_match(/Article ajouté/, body)
    assert_match(/qté 1 → 3/, body)
  end

  test "confirm_reception lets the order's author mark it received manually" do
    order = orders(:one)
    order.update!(user: users(:one))
    assert_nil order.reception_confirmed_at

    patch confirm_reception_api_order_url(order)
    assert_response :success

    order.reload
    assert order.reception_confirmed_at.present?
  end

  test "confirm_reception is idempotent — it never resets an already-confirmed timestamp" do
    order = orders(:one)
    order.update!(user: users(:one), reception_confirmed_at: 2.days.ago)
    original_timestamp = order.reception_confirmed_at

    patch confirm_reception_api_order_url(order)
    assert_response :success

    order.reload
    assert_in_delta original_timestamp, order.reception_confirmed_at, 1.second
  end

  test "confirm_reception refuses to confirm another user's order for a non-admin" do
    delete logout_url
    post login_url, params: { email: users(:two).email, password: "password123" }
    order = orders(:one)
    order.update!(user: users(:one))

    patch confirm_reception_api_order_url(order)
    assert_response :not_found
    assert_nil order.reload.reception_confirmed_at
  end

  test "confirm_reception lets an admin confirm any order, not just their own" do
    order = orders(:two)
    order.update!(user: users(:two))

    patch confirm_reception_api_order_url(order)
    assert_response :success
    assert order.reload.reception_confirmed_at.present?
  end

  test "create marks email_sent_at once the mail actually goes out" do
    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC Test Fixture",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 10.0 } ]
    }
    assert_response :success
    order = Order.order(:id).last
    assert order.email_sent_at.present?
  end

  test "create keeps the order but leaves email_sent_at blank when the mailer raises" do
    original = OrderMailer.method(:send_order)
    OrderMailer.define_singleton_method(:send_order) { |*, **| raise "Resend API error: 422 simulated failure" }

    begin
      post api_orders_url, params: {
        chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC Test Fixture",
        items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 10.0 } ]
      }
    ensure
      OrderMailer.define_singleton_method(:send_order, original)
    end

    assert_response :unprocessable_entity
    body = JSON.parse(response.body)
    assert body["order_number"].present?, "the response should still report which order was created despite the failure"

    order = Order.find_by(number: body["order_number"])
    assert order, "the order (and its lines) must survive even though the e-mail failed"
    assert_nil order.email_sent_at
  end

  test "create ignores the client-submitted price for a confidential supplier and stores the real catalog price" do
    confidential_supplier = Supplier.create!(name: "Fournisseur confidentiel", confidential_pricing: true, email: "commandes@fournisseur-conf.ch")
    Product.create!(supplier: confidential_supplier, reference: "ART-CONF", name: "Article confidentiel", famille: "Adjuvants", unit_price: 1200.0)

    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "Fournisseur confidentiel",
      # The client never saw the real price (masked to 0 by Api::ProductsController#index)
      # and submits 0, as it always would for a confidential product.
      items: [ { article: "ART-CONF", designation: "Article confidentiel", qty: 2, prix: 0 } ]
    }
    assert_response :success

    line = Order.order(:id).last.order_lines.sole
    assert_equal 1200.0, line.unit_price.to_f
  end

  test "create uses the depot's external price for a consortium chantier, ignoring the client-submitted price" do
    depot = Supplier.create!(name: "Matériel Induni")
    Product.create!(supplier: depot, reference: "MAT-1", name: "Echelle", famille: "Echelle", unit_price: 100.0, prix_externe: 150.0)
    Chantier.create!(nom: "9999-Consortium Test", consortium: true)

    post api_orders_url, params: {
      chantier: "9999-Consortium Test", delai: "Urgent", supplier: "Matériel Induni",
      items: [ { article: "MAT-1", designation: "Echelle", qty: 2, prix: 1.0 } ]
    }
    assert_response :success

    line = Order.order(:id).last.order_lines.sole
    assert_equal 150.0, line.unit_price.to_f
  end

  test "create uses the depot's internal price for Induni's own (non-consortium) chantier" do
    depot = Supplier.create!(name: "Matériel Induni")
    Product.create!(supplier: depot, reference: "MAT-2", name: "Echelle", famille: "Echelle", unit_price: 100.0, prix_externe: 150.0)
    Chantier.create!(nom: "9999-Chantier Propre", consortium: false)

    post api_orders_url, params: {
      chantier: "9999-Chantier Propre", delai: "Urgent", supplier: "Matériel Induni",
      items: [ { article: "MAT-2", designation: "Echelle", qty: 2, prix: 1.0 } ]
    }
    assert_response :success

    line = Order.order(:id).last.order_lines.sole
    assert_equal 100.0, line.unit_price.to_f
  end

  test "create uses the depot's external price when any duplicate Chantier row for that nom is consortium" do
    # Un même nom de chantier existe parfois sous plusieurs lignes Chantier
    # (une par combinaison technicien/contremaître/chef d'équipe). Si elles
    # ne sont pas (encore) synchronisées sur "consortium", une seule vraie
    # suffit à trancher : sous-facturer un chantier consortium coûte plus
    # cher à Induni qu'une application par excès.
    depot = Supplier.create!(name: "Matériel Induni")
    Product.create!(supplier: depot, reference: "MAT-3", name: "Echelle", famille: "Echelle", unit_price: 100.0, prix_externe: 150.0)
    Chantier.create!(nom: "9999-Chantier Mixte", chef_equipe: "A", consortium: false)
    Chantier.create!(nom: "9999-Chantier Mixte", chef_equipe: "B", consortium: true)

    post api_orders_url, params: {
      chantier: "9999-Chantier Mixte", delai: "Urgent", supplier: "Matériel Induni",
      items: [ { article: "MAT-3", designation: "Echelle", qty: 2, prix: 1.0 } ]
    }
    assert_response :success

    line = Order.order(:id).last.order_lines.sole
    assert_equal 150.0, line.unit_price.to_f
  end

  test "index exposes the real total/prices only to a user with analysis rights, and always flags the order as confidential" do
    confidential_supplier = Supplier.create!(name: "Fournisseur confidentiel", confidential_pricing: true)
    product = Product.create!(supplier: confidential_supplier, reference: "ART-CONF", name: "Article confidentiel", famille: "Adjuvants", unit_price: 1200.0)
    order = Order.create!(supplier: confidential_supplier, user: users(:two), order_date: Date.current, notes: "Chantier: X")
    order.order_lines.create!(product: product, quantity: 2, unit_price: 1200.0)

    delete logout_url
    basic = users(:two)
    basic.update!(admin: false, can_view_analysis: false)
    ChantierAssignment.create!(user: basic, chantier: Chantier.create!(nom: "X"))
    post login_url, params: { email: basic.email, password: "password123" }

    get api_orders_url
    assert_response :success
    row = JSON.parse(response.body).find { |o| o["id"] == order.id }
    assert_equal true, row["confidential"]
    assert_equal 0.0, row["total"]
    assert_equal 0.0, row["items"].first["prix"]

    delete logout_url
    basic.update!(can_view_analysis: true)
    post login_url, params: { email: basic.email, password: "password123" }

    get api_orders_url
    assert_response :success
    row = JSON.parse(response.body).find { |o| o["id"] == order.id }
    assert_equal true, row["confidential"]
    assert_equal 2400.0, row["total"]
    assert_equal 1200.0, row["items"].first["prix"]
  end

  test "create requires approval when the order exceeds the supplier's own threshold, even with no personal order_limit" do
    supplier = Supplier.create!(name: "HGC", approval_threshold: 10_000) unless Supplier.exists?(name: "HGC")
    Supplier.find_by(name: "HGC").update!(approval_threshold: 10_000)
    assert_nil users(:one).order_limit
    assert_nil users(:one).approver_email

    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 15_000 } ]
    }
    assert_response :success
    body = JSON.parse(response.body)
    assert body["needs_approval"]
    assert_match(/seuil de validation Achats/, body["message"])

    order = Order.find(body["order_id"])
    assert_equal "pending_approval", order.approval_status
    assert order.approver_email.present?, "should fall back to an admin's e-mail when the user has none configured"
  end

  test "create does not require approval below the supplier's threshold" do
    Supplier.find_or_create_by!(name: "HGC") { |s| s.approval_threshold = 10_000 }.update!(approval_threshold: 10_000)

    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 500 } ]
    }
    assert_response :success
    body = JSON.parse(response.body)
    assert_not body["needs_approval"]
  end

  test "create routes a supplier-threshold approval to the catalog's responsable achat" do
    buyer = User.create!(
      email: "buyer.test@induni.ch", password: "password123",
      first_name: "Emilie", last_name: "Baranski"
    )
    Supplier.find_or_create_by!(name: "HGC")
            .update!(approval_threshold: 1_000, responsable_achat: "Emilie Baranski")

    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 1_500 } ]
    }
    assert_response :success
    order = Order.find(JSON.parse(response.body)["order_id"])
    assert_equal buyer.email, order.approver_email
  ensure
    User.find_by(email: "buyer.test@induni.ch")&.destroy
  end

  test "create routes an order above CHF 5'000 to the chantier's conducteur de travaux, even without a supplier threshold" do
    Chantier.create!(nom: "12345-Chantier Test", email_conducteur_travaux: "conducteur@induni.ch")

    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC Test Fixture",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 6_000 } ]
    }
    assert_response :success
    body = JSON.parse(response.body)
    assert body["needs_approval"]
    assert_match(/seuil général/, body["message"])
    order = Order.find(body["order_id"])
    assert_equal "conducteur@induni.ch", order.approver_email
  end

  test "create defaults a contremaître's N+1 to the chantier's conducteur de travaux, overriding their personal approver" do
    users(:one).update!(job_function: "CONTREMAITRE", order_limit: 100, approver_email: "someone.else@induni.ch")
    Chantier.create!(nom: "12345-Chantier Test", email_conducteur_travaux: "conducteur@induni.ch")

    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC Test Fixture",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 200 } ]
    }
    assert_response :success
    order = Order.find(JSON.parse(response.body)["order_id"])
    assert_equal "conducteur@induni.ch", order.approver_email
  end

  test "create requires approval above CHF 3'000 for a contremaître with no personal order_limit set" do
    users(:one).update!(job_function: "CONTREMAITRE", order_limit: nil)
    Chantier.create!(nom: "12345-Chantier Test", email_conducteur_travaux: "conducteur@induni.ch")

    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC Test Fixture",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 3_500 } ]
    }
    assert_response :success
    body = JSON.parse(response.body)
    assert body["needs_approval"]
    order = Order.find(body["order_id"])
    assert_equal "conducteur@induni.ch", order.approver_email
  end

  test "create still blocks a chef d'équipe at CHF 3'000 even if their personal order_limit is set higher" do
    users(:one).update!(job_function: "CHEF D'EQUIPE", order_limit: 4_500, approver_email: "someone.else@induni.ch")
    Chantier.create!(nom: "12345-Chantier Test", email_conducteur_travaux: "conducteur@induni.ch")

    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC Test Fixture",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 3_500 } ]
    }
    assert_response :success
    body = JSON.parse(response.body)
    assert body["needs_approval"], "a Chef d'équipe must never be able to raise their own cap above CHF 3'000"
    order = Order.find(body["order_id"])
    assert_equal "conducteur@induni.ch", order.approver_email
  end

  test "create lets a contremaître order up to CHF 3'000 without approval" do
    users(:one).update!(job_function: "CONTREMAITRE", order_limit: nil)
    Chantier.create!(nom: "12345-Chantier Test", email_conducteur_travaux: "conducteur@induni.ch")

    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC Test Fixture",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 3_000 } ]
    }
    assert_response :success
    body = JSON.parse(response.body)
    assert_not body["needs_approval"]
  end

  test "create keeps a non-site-lead user's own approver_email for a personal-limit approval" do
    users(:one).update!(job_function: "ACHETEUR", order_limit: 100, approver_email: "someone.else@induni.ch")
    Chantier.create!(nom: "12345-Chantier Test", email_conducteur_travaux: "conducteur@induni.ch")

    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC Test Fixture",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 200 } ]
    }
    assert_response :success
    order = Order.find(JSON.parse(response.body)["order_id"])
    assert_equal "someone.else@induni.ch", order.approver_email
  end

  test "resend retries with the exact recipients from the original attempt and marks it sent" do
    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC Test Fixture",
      to: "fournisseur@example.ch", cc: "copie@induni.ch",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 10.0 } ]
    }
    order = Order.order(:id).last
    order.update!(email_sent_at: nil) # simulate the original send having failed
    ActionMailer::Base.deliveries.clear

    post resend_api_order_url(order)
    assert_response :success

    order.reload
    assert order.email_sent_at.present?
    mail = ActionMailer::Base.deliveries.last
    assert_equal [ "fournisseur@example.ch" ], mail.to
    assert_includes mail.cc, "copie@induni.ch"
  end

  test "resend refuses to retry another user's order for a non-admin" do
    order = orders(:one)
    order.update!(user: users(:one), sent_to: "x@example.ch")
    delete logout_url
    post login_url, params: { email: users(:two).email, password: "password123" }

    post resend_api_order_url(order)
    assert_response :not_found
  end

  test "pending_approvals lists only orders awaiting the current user's approval" do
    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC Test Fixture",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 6_000 } ]
    }
    order = Order.order(:id).last
    approver = User.create!(email: "approver.test@induni.ch", password: "password123", first_name: "App", last_name: "Rover")
    order.update!(approver_email: approver.email)

    delete logout_url
    post login_url, params: { email: approver.email, password: "password123" }

    get pending_approvals_api_orders_url
    assert_response :success
    ids = JSON.parse(response.body).map { |o| o["id"] }
    assert_includes ids, order.id
  ensure
    User.find_by(email: "approver.test@induni.ch")&.destroy
  end

  test "approve marks the order approved and notifies its author, only for the resolved approver" do
    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC Test Fixture",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 6_000 } ]
    }
    order = Order.order(:id).last
    approver = User.create!(email: "approver.test@induni.ch", password: "password123", first_name: "App", last_name: "Rover")
    order.update!(approver_email: approver.email)

    # A logged-in user who isn't the resolved approver (nor admin) can't approve it.
    delete logout_url
    post login_url, params: { email: users(:two).email, password: "password123" }
    post approve_api_order_url(order)
    assert_response :forbidden
    assert order.reload.pending_approval?

    delete logout_url
    post login_url, params: { email: approver.email, password: "password123" }
    ActionMailer::Base.deliveries.clear

    post approve_api_order_url(order)
    assert_response :success
    assert order.reload.approved?
    mail = ActionMailer::Base.deliveries.last
    assert_includes mail.to, order.user.email
  ensure
    User.find_by(email: "approver.test@induni.ch")&.destroy
  end

  test "refuse marks the order refused with a comment and notifies its author" do
    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC Test Fixture",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 6_000 } ]
    }
    order = Order.order(:id).last
    approver = User.create!(email: "approver.test@induni.ch", password: "password123", first_name: "App", last_name: "Rover")
    order.update!(approver_email: approver.email)

    delete logout_url
    post login_url, params: { email: approver.email, password: "password123" }

    post refuse_api_order_url(order), params: { comment: "Budget dépassé" }
    assert_response :success
    order.reload
    assert order.refused?
    assert_equal "Budget dépassé", order.approval_comment
  ensure
    User.find_by(email: "approver.test@induni.ch")&.destroy
  end

  test "next_number returns a -V2 version number when modifies_order_id is provided" do
    original = orders(:one)
    original.update!(number: "ESHOP_INDUNI_38")

    get next_number_api_orders_url, params: { modifies_order_id: original.id }
    assert_response :success
    assert_equal "ESHOP_INDUNI_38-V2", JSON.parse(response.body)["number"]
  end

  test "create modifying a previous order reuses its number suffixed -V2" do
    original = orders(:one)
    original.update!(number: "ESHOP_INDUNI_38")

    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: original.supplier.name,
      modifies_order_id: original.id,
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 10.0 } ]
    }
    assert_response :success
    assert_equal "ESHOP_INDUNI_38-V2", JSON.parse(response.body)["order_number"]
  end

  test "cancel notifies the supplier, marks the order cancelled and keeps it out of future cancellation" do
    order = orders(:one)
    order.update!(user: users(:one), sent_to: "fournisseur@example.ch")
    ActionMailer::Base.deliveries.clear

    post cancel_api_order_url(order)
    assert_response :success
    body = JSON.parse(response.body)
    assert body["success"]
    assert body["cancelledAt"].present?

    order.reload
    assert order.cancelled?
    assert order.excluded_from_reporting?

    mail = ActionMailer::Base.deliveries.last
    assert_equal [ "fournisseur@example.ch" ], mail.to
    assert_match(/Annulation/, mail.subject)
    assert_includes mail.subject, order.number

    post cancel_api_order_url(order)
    assert_response :unprocessable_entity
  end

  test "cancel refuses to cancel another user's order for a non-admin" do
    order = orders(:one)
    order.update!(user: users(:one))
    delete logout_url
    post login_url, params: { email: users(:two).email, password: "password123" }

    post cancel_api_order_url(order)
    assert_response :not_found
    assert_not order.reload.cancelled?
  end

  test "index flags a cancelled order and a superseded order as excluded from reporting" do
    cancelled = orders(:one)
    cancelled.update!(cancelled_at: Time.current)

    original = orders(:two)
    Order.create!(supplier: original.supplier, order_date: Date.current, modifies_order: original)

    get api_orders_url
    assert_response :success
    rows = JSON.parse(response.body)

    cancelled_row = rows.find { |o| o["id"] == cancelled.id }
    assert cancelled_row["cancelled"]
    assert cancelled_row["excludedFromReporting"]

    superseded_row = rows.find { |o| o["id"] == original.id }
    assert superseded_row["supersededByNumber"].present?
    assert superseded_row["excludedFromReporting"]
  end

  test "relance sends a manual reminder for an order without supplier reception" do
    order = Order.create!(supplier: Supplier.create!(name: "Fournisseur R", email: "f@fournisseur.ch"), user: users(:one),
                          order_date: Date.current, notes: "Chantier: X | Délai: Y", email_sent_at: 2.days.ago, sent_to: "f@fournisseur.ch")

    get relance_preview_api_order_url(order)
    assert_response :success
    assert_includes JSON.parse(response.body)["body"], order.number

    assert_emails 1 do
      post relance_api_order_url(order)
    end
    assert_response :success
    order.reload
    assert_equal "manuel", order.relance_kind
    assert order.relance_sent_at.present?
  end

  test "relance is refused once the supplier has confirmed reception" do
    order = Order.create!(supplier: Supplier.create!(name: "Fournisseur R2", email: "f@fournisseur.ch"), user: users(:one),
                          order_date: Date.current, email_sent_at: 2.days.ago, reception_confirmed_at: 1.day.ago)

    assert_no_emails { post relance_api_order_url(order) }
    assert_response :unprocessable_entity
  end

  test "create stores the pickup flag (enlèvement dépôt) for HG COMMERCIALE and drops delivery fees" do
    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "20.10.2026", supplier: "HG COMMERCIALE", pickup: true,
      extra_charges: [ { label: "Transport HGC fixe", amount: 85 } ],
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 10.0 } ]
    }
    assert_response :success
    order = Order.order(:id).last
    assert order.pickup?
    assert_equal [], order.extra_charges
    assert_equal 10.0, order.grand_total
  end

  test "create ignores the pickup flag for any supplier other than HG COMMERCIALE" do
    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "20.10.2026", supplier: "Canplast", pickup: true,
      extra_charges: [ { label: "Livraison Canplast", amount: 150 } ],
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 10.0 } ]
    }
    assert_response :success
    order = Order.order(:id).last
    assert_not order.pickup?
    assert_equal 160.0, order.grand_total
  end

  test "in the admin test environment every order e-mail goes to the test recipient only, never to the supplier" do
    post api_test_profile_url, params: { profile: "Développement" }
    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "20.10.2026", supplier: "HGC Test Fixture",
      to: "vrai-fournisseur@exemple.ch", cc: "technicien@induni.ch",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 10.0 } ]
    }
    assert_response :success
    assert JSON.parse(response.body)["test_mode"]

    mail = ActionMailer::Base.deliveries.last
    assert_equal [ "pomontaut@induni.ch" ], mail.to
    assert_not_includes Array(mail.cc), "technicien@induni.ch"
    assert_match(/\A\[TEST\] /, mail.subject)
  end

  test "outside the test environment the supplier still receives the order" do
    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "20.10.2026", supplier: "HGC Test Fixture",
      to: "vrai-fournisseur@exemple.ch",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 10.0 } ]
    }
    assert_response :success
    assert_equal [ "vrai-fournisseur@exemple.ch" ], ActionMailer::Base.deliveries.last.to
  end

  test "in the test environment an approval request goes to the test recipient, not the real approver" do
    users(:one).update!(order_limit: 5, approver_email: "vrai-approbateur@induni.ch")
    post api_test_profile_url, params: { profile: "Développement" }
    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "20.10.2026", supplier: "HGC Test Fixture",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 100.0 } ]
    }
    assert_response :success
    assert JSON.parse(response.body)["needs_approval"]
    assert_equal "pomontaut@induni.ch", Order.order(:id).last.approver_email
  end

  test "index (dashboard) only lists orders of the chantiers the user is assigned to" do
    supplier = Supplier.create!(name: "Fournisseur dashboard")
    user = users(:two)
    user.update!(admin: false, chantier_access_scope: "own")
    assigned = Chantier.create!(nom: "12345-Affecté")
    ChantierAssignment.create!(user: user, chantier: assigned)
    Order.create!(supplier: supplier, user: users(:one), notes: "Chantier: 12345-Affecté | Délai souhaité: 20.10.2026")
    Order.create!(supplier: supplier, user: user, notes: "Chantier: 99999-Pas affecté | Délai souhaité: 20.10.2026")

    delete logout_url
    post login_url, params: { email: user.email, password: "password123" }
    get api_orders_url
    chantiers = JSON.parse(response.body).map { |o| o["chantier"] }
    assert_equal [ "12345-Affecté" ], chantiers
  end

  test "create sends the order to both supplier addresses by default" do
    Supplier.create!(name: "Fournisseur double", email: "principal@f.ch", email_secondaire: "second@f.ch")
    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "20.10.2026", supplier: "Fournisseur double",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 10.0 } ]
    }
    assert_response :success
    assert_equal [ "principal@f.ch", "second@f.ch" ], ActionMailer::Base.deliveries.last.to
  end

  test "create sends the order to every address of a multi-address supplier" do
    Supplier.create!(name: "Fournisseur triple", email: "a@f.ch; b@f.ch; c@f.ch")
    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "20.10.2026", supplier: "Fournisseur triple",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 10.0 } ]
    }
    assert_response :success
    assert_equal [ "a@f.ch", "b@f.ch", "c@f.ch" ], ActionMailer::Base.deliveries.last.to
  end

  def sent_order(number: nil)
    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "20.10.2026", supplier: "HGC Test Fixture",
      items: [ { article: "ART-1", designation: "Article test", qty: 1, prix: 10.0 } ]
    }
    Order.find(JSON.parse(response.body)["order_id"])
  end

  test "pdf (trombone du Dashboard) renvoie le bon de commande avec n° de commande, chantier et fournisseur dans le nom" do
    order = sent_order
    get pdf_api_order_url(order)
    assert_response :success
    assert_equal "application/pdf", response.media_type
    assert response.body.start_with?("%PDF")
    filename = response.headers["Content-Disposition"][/filename="?([^";]+)/, 1]
    assert_equal order.pdf_filename, filename
    assert_includes filename, order.number
    assert_includes filename, "12345-Chantier_Test"
    assert_includes filename, "HGC_Test_Fixture"
    assert filename.end_with?(".pdf")
  end

  test "pdf est refusé hors périmètre (commande d'un chantier non visible) ou sans connexion" do
    order = sent_order
    delete logout_url
    get pdf_api_order_url(order)
    assert_response :unauthorized

    post login_url, params: { email: users(:two).email, password: "password123" }
    get pdf_api_order_url(order)
    assert_includes [ 403, 404 ], response.status unless users(:two).admin?
  end

  test "forward sends a copy of an already-sent order to another address, with a hidden copy (Cci) to the sender" do
    order = sent_order
    original_sent_to = order.sent_to
    ActionMailer::Base.deliveries.clear
    post forward_api_order_url(order), params: { to: "yannick.mace@hgc.ch; autre@hgc.ch", bcc_me: true }
    assert_response :success

    mail = ActionMailer::Base.deliveries.last
    assert_equal [ "yannick.mace@hgc.ch", "autre@hgc.ch" ], mail.to
    assert_equal [ users(:one).email ], mail.bcc
    assert_equal 1, mail.attachments.size
    assert_match(/#{order.number}/, mail.subject)
    assert_equal original_sent_to.to_s, order.reload.sent_to.to_s, "l'historique d'envoi d'origine n'est pas modifié"
  end

  test "forward without bcc_me adds no hidden copy; invalid or unsent orders are refused" do
    order = sent_order
    post forward_api_order_url(order), params: { to: "yannick.mace@hgc.ch", bcc_me: false }
    assert_response :success
    assert_empty Array(ActionMailer::Base.deliveries.last.bcc)

    post forward_api_order_url(order), params: { to: "pas-une-adresse" }
    assert_response :unprocessable_entity

    order.update!(email_sent_at: nil)
    post forward_api_order_url(order), params: { to: "yannick.mace@hgc.ch" }
    assert_response :unprocessable_entity
  end

  test "in the test environment forward is redirected to the test recipient" do
    order = sent_order
    post api_test_profile_url, params: { profile: "Développement" }
    ActionMailer::Base.deliveries.clear
    post forward_api_order_url(order), params: { to: "yannick.mace@hgc.ch", bcc_me: true }
    assert_response :success
    assert_equal [ "pomontaut@induni.ch" ], ActionMailer::Base.deliveries.last.to
  end

  test "destroy lets an administrator delete a dashboard order (with its lines) and never reuses its number" do
    order = sent_order
    number = order.number
    assert_difference({ "Order.count" => -1, "OrderLine.count" => -1 }) do
      delete api_order_url(order)
    end
    assert_response :success
    assert JSON.parse(response.body)["success"]
    assert_not Order.exists?(order.id)
    assert_operator Order.next_number[/\d+/].to_i, :>, number[/\d+/].to_i
  end

  test "destroy is refused to a non-administrator and the order stays" do
    order = sent_order
    delete logout_url
    user = users(:two)
    user.update!(admin: false)
    ChantierAssignment.create!(user: user, chantier: Chantier.create!(nom: "12345-Chantier Test"))
    post login_url, params: { email: user.email, password: "password123" }

    delete api_order_url(order)
    assert_response :forbidden
    assert Order.exists?(order.id)
  end

  test "destroy answers 404 for an unknown order" do
    delete api_order_url(id: 99_999_999)
    assert_response :not_found
  end

  def order_with(supplier_name, chantier, article_ref, article_name)
    supplier = Supplier.find_or_create_by!(name: supplier_name)
    product = Product.find_or_create_by!(supplier: supplier, reference: article_ref) { |p| p.name = article_name; p.unit_price = 10 }
    order = Order.create!(supplier: supplier, user: users(:one), notes: "Chantier: #{chantier} | Délai souhaité: 20.10.2026", email_sent_at: Time.current)
    order.order_lines.create!(product: product, quantity: 2, unit_price: 10)
    order
  end

  test "index?q= finds orders by article name or reference, ignoring accents, case and word order — beyond the 100 latest" do
    target = order_with("Canplast", "62606-Vuette", "100054343", "Caniveau de câbles zingué Swisscom")
    order_with("HG COMMERCIALE", "62606-Vuette", "ART-XYZ", "Tuyau PVC")
    105.times { order_with("HG COMMERCIALE", "62606-Vuette", "ART-XYZ", "Tuyau PVC") } # repousse la cible hors des 100 dernières
    Order.where(id: target.id).update_all(created_at: 2.years.ago)

    get api_orders_url
    assert_not_includes JSON.parse(response.body).map { |o| o["no"] }, target.number, "hors des 100 dernières sans recherche"

    [ "100054343", "CANIVEAU cables", "swisscom zingue", "caniveau 100054343" ].each do |q|
      get api_orders_url, params: { q: q }
      assert_equal [ target.number ], JSON.parse(response.body).map { |o| o["no"] }, "recherche « #{q} »"
    end

    get api_orders_url, params: { q: "introuvable-xyz" }
    assert_equal [], JSON.parse(response.body)
  end

  test "index?q= also matches the order number and the supplier, and never exposes orders outside the user's chantiers" do
    mine = order_with("Canplast", "12345-Affecté", "REF-A", "Coude PVC")
    other = order_with("Canplast", "99999-Pas à moi", "REF-A", "Coude PVC")
    user = users(:two)
    user.update!(admin: false, chantier_access_scope: "own")
    ChantierAssignment.create!(user: user, chantier: Chantier.create!(nom: "12345-Affecté"))

    delete logout_url
    post login_url, params: { email: user.email, password: "password123" }
    get api_orders_url, params: { q: "coude" }
    assert_equal [ mine.number ], JSON.parse(response.body).map { |o| o["no"] }
    get api_orders_url, params: { q: mine.number }
    assert_equal [ mine.number ], JSON.parse(response.body).map { |o| o["no"] }
    get api_orders_url, params: { q: other.number }
    assert_equal [], JSON.parse(response.body)
  end

  test "index exposes a foreign-currency order in its currency with the CHF conversion, and the transmission note" do
    sup = Supplier.create!(name: "Fonderie test")
    prod = Product.create!(supplier: sup, reference: "X1", name: "Grille", unit_price: 100)
    o = Order.create!(supplier: sup, status: "sent", notes: "Chantier: 35606-Test | Délai souhaité: 01.12.2026",
                      currency: "EUR", chf_rate: 0.944, transmitted_via: "Transmise hors e-shop BC-1")
    o.order_lines.create!(product: prod, quantity: 10, unit_price: 100)
    get "/api/orders"
    row = JSON.parse(response.body).find { |r| r["id"] == o.id }
    assert_equal "EUR", row["currency"]
    assert_equal 1000.0, row["totalOriginal"]
    assert_equal 944.0, row["total"]
    assert_equal 0.944, row["chfRate"]
    assert_equal "Transmise hors e-shop BC-1", row["transmittedVia"]
    assert_equal 1000.0, o.total
    assert_equal 944.0, o.total_chf
  end

  test "create en EUR enregistre la devise, le cours serveur et rend le PDF dans la devise" do
    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC Test Fixture", currency: "EUR",
      items: [ { article: "ART-EUR", designation: "Article test EUR", qty: 2, prix: 100.0 } ]
    }
    assert_response :success
    order = Order.order(:id).last
    assert_equal "EUR", order.currency
    assert_in_delta Order.chf_rate_for("EUR"), order.chf_rate.to_f, 0.0001
    assert_in_delta 200 * order.chf_rate.to_f, order.total_chf.to_f, 0.01
    assert_includes ApplicationController.render(template: "orders/bon_de_commande", layout: false, assigns: { order: order }), "EUR 200.00"
  end

  test "create avec une devise inconnue retombe sur CHF" do
    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC Test Fixture", currency: "GBP",
      items: [ { article: "ART-GBP", designation: "Article test", qty: 1, prix: 10.0 } ]
    }
    assert_equal "CHF", Order.order(:id).last.currency
  end

  test "article générique refusé hors profil Conducteur de travaux" do
    users(:one).update!(admin: false, can_read: true) # les administrateurs y ont droit
    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC Test Fixture",
      items: [ { article: "X", designation: "Libre", qty: 1, prix: 10.0, generic: true } ]
    }
    assert_response :forbidden
  end

  test "article générique accepté pour un conducteur de travaux" do
    users(:one).update!(job_function: "CONDUCTEUR DE TRAVAUX")
    post api_orders_url, params: {
      chantier: "12345-Chantier Test", delai: "Urgent", supplier: "HGC Test Fixture",
      items: [ { article: "X", designation: "Libre", qty: 1, prix: 10.0, generic: true } ]
    }
    assert_response :success
    assert_match(/\AGEN-/, Order.order(:id).last.order_lines.first.product.reference)
  end
end
