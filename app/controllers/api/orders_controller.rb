class Api::OrdersController < ApplicationController
  skip_before_action :verify_authenticity_token

  # Toute commande dépassant ce montant nécessite la validation du conducteur
  # de travaux du chantier concerné, quels que soient le plafond personnel de
  # l'utilisateur ou le seuil propre au fournisseur.
  GLOBAL_APPROVAL_THRESHOLD = 5000

  # Profils dont le N+1 par défaut est le conducteur de travaux du chantier
  # de la commande, plutôt que leur approbateur personnel habituel (voir
  # User::JOB_FUNCTIONS).
  SITE_LEAD_JOB_FUNCTIONS = [ "CONTREMAITRE", "CHEF D'EQUIPE" ].freeze

  # Plafond imposé à tous les profils Contremaître/Chef d'équipe, quel que
  # soit leur order_limit personnel configuré en admin : un plafond
  # personnel plus bas reste prioritaire (règle la plus stricte l'emporte),
  # mais aucun profil de ce type ne peut jamais dépasser ce montant sans
  # validation du conducteur de travaux.
  SITE_LEAD_ORDER_LIMIT = 3000

  # Lets the client show/pre-fill the real order number in the "Vérifier et
  # envoyer" step before the order actually exists. See Order.next_number.
  def next_number
    modifies_order = Order.find_by(id: params[:modifies_order_id]) if params[:modifies_order_id].present?
    render json: { number: modifies_order ? Order.next_version_number(modifies_order) : Order.next_number }
  end

  # Manual fallback for the reception accusé — the automated e-mail button
  # depends on the fournisseur actually receiving, opening and clicking a
  # link in the e-mail, which isn't reliable enough on its own (spam
  # filters, someone else opening the mailbox, etc.). This lets whoever
  # created the order mark it received themselves (phone call, an ordinary
  # e-mail reply, etc.) — no dependency on the fournisseur clicking anything.
  def confirm_reception
    order = current_user&.admin? ? Order.find(params[:id]) : Order.find_by!(id: params[:id], user: current_user)
    order.update!(reception_confirmed_at: Time.current) unless order.reception_confirmed?
    render json: { success: true, receptionConfirmedAt: order.reception_confirmed_at.strftime("%d.%m.%Y %H:%M") }
  rescue ActiveRecord::RecordNotFound
    render json: { error: "Commande introuvable" }, status: :not_found
  end

  # Relance manuelle d'un fournisseur sans retour (voir OrderRelance) : le
  # texte exact de l'e-mail est d'abord affiché (#relance_preview) pour
  # confirmation côté client.
  def relance_preview
    order = find_own_order
    render json: { subject: OrderRelance.subject(order), body: OrderRelance.body(order), to: order.sent_to.presence || order.supplier&.order_emails }
  rescue ActiveRecord::RecordNotFound
    render json: { error: "Commande introuvable" }, status: :not_found
  end

  def relance
    order = find_own_order
    return render json: { error: "Cette commande ne peut pas être relancée (non envoyée, déjà confirmée ou annulée)." }, status: :unprocessable_entity unless OrderRelance.relanceable?(order)

    OrderRelance.deliver!(order, kind: "manuel")
    render json: { success: true, relanceSentAt: order.relance_sent_at.in_time_zone(OrderRelance::TIME_ZONE).strftime("%d.%m.%Y %H:%M") }
  rescue ActiveRecord::RecordNotFound
    render json: { error: "Commande introuvable" }, status: :not_found
  rescue => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def index
    # Dashboard : un utilisateur ne voit que les commandes des chantiers qui lui
    # sont visibles/affectés (Order.visible_to), quel que soit l'auteur.
    orders = Order.visible_to(current_user)
    # Recherche (barre du Dashboard) : sur TOUTES les commandes visibles, pas
    # seulement les 100 dernières affichées par défaut.
    searching = params[:q].present?
    orders = orders.matching_query(params[:q]) if searching
    orders = orders.includes(:supplier, :order_lines, :user, :revisions, :modifies_order).order(created_at: :desc).limit(searching ? 500 : 100)
    # Prix net confidentiel (fournisseur sous accord de confidentialité, ex.
    # Sika) : seule l'Analyse achat (accès restreint aux Achats) doit voir le
    # vrai montant. On le masque ici pour quiconque n'a pas ce droit, pour
    # que ni le Dashboard (accessible aux exploitants) ni l'onglet réseau du
    # navigateur ne puissent jamais l'exposer — `confidential` reste vrai
    # même pour un utilisateur autorisé, pour que le Dashboard (qui, lui,
    # doit toujours le masquer, indépendamment des droits du visiteur) sache
    # l'afficher comme tel.
    can_see_confidential = current_user&.admin? || current_user&.effective_can_view_analysis?
    render json: orders.map { |o|
      chantier = o.notes.to_s.match(/Chantier:\s*([^|]+)/)&.captures&.first&.strip || "—"
      confidential = o.supplier&.confidential_pricing?
      masked = confidential && !can_see_confidential
      {
        id:              o.id,
        no:              o.number,
        date:            o.order_date&.strftime("%d.%m.%Y") || o.created_at.strftime("%d.%m.%Y"),
        supplier:        o.supplier&.name,
        chantier:        chantier,
        deliveryDate:    o.notes.to_s[/Délai souhaité:\s*([^|]+)/, 1]&.strip.presence,
        total:           masked ? 0 : o.total_chf.to_f.round(2),
        currency:        o.currency.presence || "CHF",
        totalOriginal:   masked ? 0 : o.total.to_f.round(2),
        chfRate:         o.foreign_currency? ? o.chf_rate&.to_f : nil,
        transmittedVia:  o.transmitted_via.presence,
        confidential:    confidential,
        status:          o.approval_status.presence || o.status,
        user_name:       o.user&.full_name,
        user_sector:     o.user&.sector,
        receptionConfirmedAt: o.reception_confirmed_at&.strftime("%d.%m.%Y %H:%M"),
        emailSent:       o.email_sent_at.present?,
        relanceSentAt:   o.relance_sent_at&.in_time_zone(OrderRelance::TIME_ZONE)&.strftime("%d.%m.%Y %H:%M"),
        relanceKind:     o.relance_kind,
        canRelance:      OrderRelance.relanceable?(o),
        cancelled:       o.cancelled?,
        cancelledAt:     o.cancelled_at&.strftime("%d.%m.%Y %H:%M"),
        modifiesOrderNumber:  o.modifies_order&.number,
        supersededByNumber:   o.revisions.max_by(&:created_at)&.number,
        excludedFromReporting: o.excluded_from_reporting?,
        items:           o.order_lines.map { |l|
          { article: l.product&.reference, designation: l.product&.name, qty: l.quantity,
            prix: masked ? 0 : l.unit_price.to_f, catalogPrix: masked ? nil : l.catalog_price&.to_f }
        }
      }
    }
  end

  # Converts a client-built bon de commande HTML preview into a real PDF, so
  # the "Ouvrir dans Outlook" fallback (a plain mailto: link can never carry
  # an attachment itself — that's a hard browser/OS restriction) can hand the
  # user an actual PDF to attach instead of an HTML file requiring a manual
  # print-to-PDF step. Deliberately independent from the Order/OrderLine
  # models — it only ever converts an already-rendered HTML string, the same
  # way render_order_pdf does for the real send flow, so it can't be broken
  # by unrelated Order changes.
  def preview_pdf
    html = params[:html].to_s
    return render json: { error: "Contenu HTML manquant." }, status: :unprocessable_entity if html.blank?

    pdf = WickedPdf.new.pdf_from_string(html, disable_local_file_access: true, no_stop_slow_scripts: true)
    send_data pdf, filename: "#{params[:filename].presence || 'bon_de_commande'}.pdf", type: "application/pdf", disposition: "attachment"
  rescue => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def create
    chantier           = params[:chantier].to_s.strip
    delai              = params[:delai].to_s.strip
    supplier_name      = params[:supplier].to_s.strip
    items              = params[:items] || []
    contact            = params[:contact].to_s.strip.presence
    phone              = params[:phone].to_s.strip.presence
    delivery_address   = params[:adresse].to_s.strip.presence
    conducteur_travaux = ConducteurTravaux.sanitize(params[:conducteur])
    # « Enlèvement dépôt » : HG COMMERCIALE et Matériel Induni (Induni récupère la
    # commande au dépôt, aucun frais de livraison).
    # Environnement test (admin) : voir Api::TestProfilesController::TEST_RECIPIENT.
    test_mode          = Api::TestProfilesController.active_profile(session, current_user).present?
    pickup             = %w[HG\ COMMERCIALE Matériel\ Induni].include?(supplier_name) && ActiveModel::Type::Boolean.new.cast(params[:pickup]) == true
    # Matériel Induni : pas de livraison le jour même de la commande (ni date passée),
    # sauf en enlèvement au dépôt.
    if supplier_name == "Matériel Induni" && !pickup && (m = delai.match(/(\d{1,2})[.\/-](\d{1,2})[.\/-](\d{2,4})/))
      y = m[3].to_i; y += 2000 if y < 100
      wanted = (Date.new(y, m[2].to_i, m[1].to_i) rescue nil)
      if wanted && wanted <= Time.zone.today
        return render json: { error: "Matériel Induni : livraison impossible à la date du jour (ou passée). Choisissez une date ultérieure ou l'enlèvement au dépôt." }, status: :unprocessable_entity
      end
    end
    # Frais annexes (transport, RPLP, grue, remise de volume...) déjà calculés
    # et affichés côté client (transportLineItemsInduni dans catalogue.html) :
    # repris tels quels, pas recalculés ici, pour éviter de dupliquer cette
    # logique tarifaire par fournisseur côté serveur. Seule la forme est
    # validée (label/amount), jamais le montant, qui reste purement informatif
    # et n'entre dans aucun calcul de seuil d'approbation.
    extra_charges = Array(params[:extra_charges]).filter_map { |c|
      amount = c[:amount].to_f
      { "label" => c[:label].to_s.presence || "Frais annexes", "amount" => amount } unless amount.zero?
    }

    return render json: { error: "Panier vide" }, status: :unprocessable_entity if items.blank?

    # Devise du panier (CHF par défaut) : le navigateur envoie les prix déjà convertis ; le cours CHF est
    # celui du serveur. Prix confidentiels : toujours CHF.
    # Article générique (hors catalogue) : Conducteur de travaux et administrateurs (vue Développement incluse), jamais en prix confidentiel.
    if items.any? { |i| ActiveModel::Type::Boolean.new.cast(i[:generic]) }
      test_profile_name = Api::TestProfilesController.active_profile(session, current_user)
      allowed = test_profile_name.present? ? [ "Conducteur de travaux", "Contremaître", Api::TestProfilesController::TRAINING_PROFILE, Api::TestProfilesController::DEV_PROFILE ].include?(test_profile_name) : current_user&.can_generic_article?
      return render json: { error: "Article générique réservé aux conducteurs de travaux et aux administrateurs." }, status: :forbidden unless allowed
    end

    currency = params[:currency].to_s.upcase
    currency = "CHF" unless Order::CURRENCIES.include?(currency)

    supplier = Supplier.find_existing(supplier_name) || Supplier.create!(
      name: supplier_name, email: "commandes@#{supplier_name.downcase.gsub(/[^a-z0-9]/, '')}.ch"
    )

    if supplier.confidential_pricing? && items.any? { |i| ActiveModel::Type::Boolean.new.cast(i[:generic]) }
      return render json: { error: "Article générique impossible avec un fournisseur à prix confidentiel." }, status: :unprocessable_entity
    end
    currency = "CHF" if supplier.confidential_pricing?
    chf_rate = currency == "CHF" ? nil : Order.chf_rate_for(currency)
    if currency != "CHF" && !chf_rate&.positive?
      return render json: { error: "Cours #{currency}/CHF indisponible : repassez le panier en CHF." }, status: :unprocessable_entity
    end

    chantier_record = Chantier.find_by(nom: chantier)

    # Prix net confidentiel (ex. Sika) : le client ne l'a jamais vu (masqué
    # dès Api::ProductsController#index), donc item[:prix] vaut 0 — on
    # reconstitue le vrai prix depuis le catalogue pour le plafond
    # d'approbation et pour les lignes de commande elles-mêmes, plutôt que de
    # faire confiance à ce que le client a soumis.
    confidential_prices = if supplier.confidential_pricing?
      Product.where(supplier: supplier, reference: items.map { |item| item[:article].to_s })
             .pluck(:reference, :unit_price).to_h
    end

    # "Matériel Induni" (dépôt interne) a deux tarifs par article (prix vente
    # interne / externe) : externe pour un chantier consortium, interne pour
    # un chantier Induni en propre — reconstitué depuis le catalogue (pas
    # depuis ce que le client a soumis) pour que le chantier choisi fasse
    # foi, pas une valeur pouvant être trafiquée côté navigateur.
    materiel_induni_prices = if supplier.name == "Matériel Induni"
      Product.where(supplier: supplier, reference: items.map { |item| item[:article].to_s })
             .pluck(:reference, :unit_price, :prix_externe)
             .each_with_object({}) { |(ref, interne, externe), h| h[ref] = { interne: interne, externe: externe } }
    end
    # Un même nom de chantier correspond parfois à plusieurs lignes Chantier
    # (une par combinaison technicien/contremaître/chef d'équipe — voir
    # Admin::ChantiersController#update) : si elles ne sont pas encore
    # synchronisées, une seule marquée consortium suffit à trancher — sous-
    # facturer un chantier consortium coûterait plus cher à Induni qu'une
    # application par excès.
    materiel_induni_consortium = chantier.present? && Chantier.where(nom: chantier, consortium: true).exists?

    resolved_price = ->(item) {
      if confidential_prices
        confidential_prices[item[:article].to_s].to_f
      elsif materiel_induni_prices
        prices = materiel_induni_prices[item[:article].to_s]
        prices ? ((materiel_induni_consortium ? (prices[:externe] || prices[:interne]) : prices[:interne]).to_f / (chf_rate || 1)).round(chf_rate ? 2 : 10) : item[:prix].to_f
      else
        item[:prix].to_f
      end
    }

    # Trois règles d'approbation indépendantes, chacune avec son propre
    # approbateur — la plus spécifique l'emporte quand plusieurs sont
    # dépassées à la fois :
    #  1. Seuil propre au fournisseur (contrat catalogue, /admin/fournisseurs)
    #     -> l'acheteur responsable de ce catalogue (Supplier#responsable_achat).
    #  2. Seuil général de CHF 5'000 -> le conducteur de travaux du chantier.
    #  3. Plafond personnel de l'utilisateur -> son approbateur N+1 habituel,
    #     sauf pour un profil Contremaître/Chef d'équipe, dont le N+1 est
    #     toujours le conducteur de travaux du chantier de la commande, et
    #     dont le plafond ne peut de toute façon jamais dépasser
    #     SITE_LEAD_ORDER_LIMIT (CHF 3'000), quelle que soit la valeur
    #     configurée en admin.
    total = items.sum { |item| resolved_price.call(item) * item[:qty].to_i } * (chf_rate || 1) # seuils en CHF
    limit = current_user&.order_limit
    if SITE_LEAD_JOB_FUNCTIONS.include?(current_user&.job_function)
      limit = [ limit, SITE_LEAD_ORDER_LIMIT ].compact.min
    end
    chantier_conducteur_email = chantier_record&.email_conducteur_travaux.presence

    supplier_threshold_exceeded = supplier.approval_threshold.present? && total > supplier.approval_threshold.to_f
    global_threshold_exceeded   = total > GLOBAL_APPROVAL_THRESHOLD
    personal_limit_exceeded     = limit.present? && total > limit.to_f
    needs_approval = supplier_threshold_exceeded || global_threshold_exceeded || personal_limit_exceeded

    fallback_admin_email = -> { User.where(admin: true).order(:id).pick(:email) }
    approver_email =
      if supplier_threshold_exceeded
        resolved_buyer_email(supplier.responsable_achat) || fallback_admin_email.call
      elsif global_threshold_exceeded
        chantier_conducteur_email || fallback_admin_email.call
      elsif personal_limit_exceeded
        if SITE_LEAD_JOB_FUNCTIONS.include?(current_user&.job_function)
          chantier_conducteur_email || current_user&.approver_email.presence || fallback_admin_email.call
        else
          current_user&.approver_email.presence || fallback_admin_email.call
        end
      end

    approver_email = Api::TestProfilesController::TEST_RECIPIENT if test_mode && needs_approval
    approval_status = needs_approval ? "pending_approval" : "approved"
    order_status    = needs_approval ? "pending_approval" : "sent"

    modifies_order = Order.find_by(id: params[:modifies_order_id]) if params[:modifies_order_id].present?

    order = Order.create!(
      supplier:           supplier,
      user:               current_user,
      status:             order_status,
      approval_status:    approval_status,
      approver_email:     approver_email,
      order_date:         Date.today,
      notes:              "Chantier: #{chantier} | Délai souhaité: #{delai}",
      modifies_order:     modifies_order,
      contact:            contact,
      phone:              phone,
      delivery_address:   delivery_address,
      conducteur_travaux: conducteur_travaux,
      extra_charges:      pickup ? [] : extra_charges,
      currency:           currency,
      chf_rate:           chf_rate,
      pickup:             pickup
    )

    items.each do |item|
      if ActiveModel::Type::Boolean.new.cast(item[:generic])
        item = item.to_unsafe_h.merge("article" => "GEN-#{Digest::SHA1.hexdigest("#{item[:designation]}|#{item[:article]}")[0, 8]}").with_indifferent_access
      end
      product = Product.find_or_create_by!(supplier: supplier, reference: item[:article].to_s) do |p|
        p.name       = item[:designation].to_s
        p.unit_price = item[:prix].to_f
        p.supplier   = supplier
      end
      order.order_lines.create!(
        product:      product,
        quantity:     item[:qty].to_i,
        unit_price:   resolved_price.call(item),
        catalog_price: item[:catalogPrix].presence && item[:catalogPrix].to_f
      )
    end

    save_attachments(order, params[:attachments])

    if modifies_order
      # Best-effort: a notification failure must never break the order itself.
      diff = build_order_diff(modifies_order, items)
      OrderMailer.order_modified(order, modifies_order, diff, current_user).deliver_now rescue nil
    end

    if needs_approval
      # Send approval request to N+1 instead of order to supplier
      OrderMailer.approval_request(order).deliver_now rescue nil
      render json: {
        success:          true,
        needs_approval:   true,
        order_id:         order.id,
        order_number:     order.number,
        message:          "Commande #{order.number} enregistrée. #{approval_reason_message(limit, supplier, total)} — une demande d'approbation a été envoyée à #{approver_email}."
      }, status: :ok
    else
      # Send the order directly to the supplier, with the bon de commande PDF
      # attached. `to`/`cc`/`subject`/`body` let the user override the
      # recipients and message from the "Vérifier et envoyer" confirmation
      # step instead of always using the generic defaults.
      to = sanitize_email_list(params[:to])
      cc = sanitize_email_list(params[:cc])
      if test_mode
        to = Api::TestProfilesController::TEST_RECIPIENT
        cc = nil
      end
      # The order's author is always copied — even if they clear the field —
      # so a copy always lands in their own mailbox as proof the order was
      # actually sent (combined with the read receipt below, proof it was
      # read too).
      cc_addresses = (cc || "").split(",").map(&:strip)
      cc_addresses << current_user.email if current_user&.email.present?
      body    = params[:body].to_s.strip.presence
      # SGTT (hors transport de déchets) : EDAPHOS toujours en copie + remerciement en gras.
      if !test_mode && Supplier.edaphos_order?(supplier.name, items.map { |i| i[:article] })
        cc_addresses.concat(Supplier::EDAPHOS_CC_EMAILS)
        body = (body || OrderMailer::DEFAULT_BODY)
        body = body.sub(/\n\n/, "\n\n#{Supplier::EDAPHOS_THANKS}\n\n") unless body.include?(Supplier::EDAPHOS_THANKS)
      end
      cc = cc_addresses.uniq.join(", ").presence
      subject = params[:subject].to_s.strip.presence
      subject = "[TEST] #{subject || "Commande #{order.number}"}" if test_mode && !subject.to_s.start_with?("[TEST]")
      # The "Vérifier et envoyer" step pre-fills the subject with a number
      # previewed via next_number *before* the order actually exists (so the
      # user can see/edit the real-looking subject up front) — if another
      # order is created in the meantime, that preview goes stale and would
      # otherwise ship with the wrong number in the subject while the PDF
      # attachment (built from the real, just-created order) is correct.
      # The order number itself is never user-editable content, so any
      # ESHOP_NN pattern found is corrected to the real one rather than left
      # to silently mismatch the attachment.
      subject = subject.gsub(/ESHOP(?:_INDUNI)?_\d+(?:-V\d+)?/, order.number) if subject&.match?(/ESHOP(?:_INDUNI)?_\d+(?:-V\d+)?/)
      # Persisted so a failed send can be retried later (see #resend) with the
      # exact same recipients/message, instead of falling back to generic
      # defaults — and so the order is never silently mistaken for "sent"
      # (see email_sent_at below) if the mailer call raises.
      order.update!(sent_to: to, sent_cc: cc, sent_subject: subject, sent_body: body)
      pdf_content = render_order_pdf(order)
      OrderMailer.send_order(order, pdf_content, to: to, cc: cc, subject: subject, body: body, read_receipt_to: current_user&.email).deliver_now
      order.update!(email_sent_at: Time.current)
      render json: {
        success:        true,
        needs_approval: false,
        order_id:       order.id,
        order_number:   order.number,
        supplier_email: to.presence || supplier.order_emails,
        test_mode:      test_mode,
        supplier_name:  supplier.name
      }, status: :ok
    end
  rescue => e
    # The order (and its lines) is already committed at this point even if
    # the e-mail itself failed to send — email_sent_at staying blank is what
    # lets the dashboard offer a "Renvoyer" action instead of the order
    # silently looking identical to one that was actually sent.
    render json: { error: e.message, order_number: order&.number }, status: :unprocessable_entity
  end

  # Supprime définitivement une ligne du Dashboard (commande + lignes) :
  # RÉSERVÉ AUX ADMINISTRATEURS (contrôlé ici, pas seulement masqué côté
  # navigateur). Aucun e-mail n'est envoyé : si la commande était déjà partie,
  # le fournisseur n'est pas prévenu (utiliser « Annuler » pour cela). Le numéro
  # supprimé n'est jamais réattribué (OrderNumberFloor).
  def destroy
    return render json: { error: "Réservé aux administrateurs." }, status: :forbidden unless current_user&.admin?

    order = Order.find(params[:id])
    number = order.number
    Order.transaction do
      sequence = number.to_s[/\AESHOP_INDUNI_(\d+)/, 1].to_i
      OrderNumberFloor.raise_to!(sequence) if sequence.positive?
      order.destroy!
    end
    render json: { success: true, order_number: number }
  rescue ActiveRecord::RecordNotFound
    render json: { error: "Commande introuvable" }, status: :not_found
  rescue => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  # Bon de commande PDF d'une commande du Dashboard (trombone 📎) : regénéré à la
  # demande avec le même gabarit que l'envoi (le PDF n'est pas stocké). Périmètre =
  # Order.visible_to (chantiers visibles), jamais seulement « ses » commandes ;
  # le gabarit masque déjà prix et montants des fournisseurs à prix confidentiel.
  def pdf
    order = Order.visible_to(current_user).find(params[:id])
    send_data render_order_pdf(order), filename: order.pdf_filename, type: "application/pdf", disposition: "attachment"
  rescue ActiveRecord::RecordNotFound
    render json: { error: "Commande introuvable" }, status: :not_found
  rescue => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  # Retries sending a previously-created order whose initial e-mail failed —
  # reuses the exact recipients/subject/body from the original attempt.
  def resend
    order = current_user&.admin? ? Order.find(params[:id]) : Order.find_by!(id: params[:id], user: current_user)
    pdf_content = render_order_pdf(order)
    OrderMailer.send_order(
      order, pdf_content,
      to: order.sent_to, cc: order.sent_cc, subject: order.sent_subject, body: order.sent_body,
      read_receipt_to: order.user&.email
    ).deliver_now
    order.update!(email_sent_at: Time.current)
    render json: { success: true, order_number: order.number }
  rescue ActiveRecord::RecordNotFound
    render json: { error: "Commande introuvable" }, status: :not_found
  rescue => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  # Envoie une copie d'une commande DÉJÀ envoyée à une ou plusieurs adresses
  # supplémentaires (ex. un contact fournisseur oublié dans la fiche), avec,
  # si demandé, une copie cachée (Cci) à l'utilisateur qui déclenche l'envoi —
  # même PDF, mêmes objet/texte que l'envoi d'origine ; l'historique de la
  # commande (destinataires d'origine, date d'envoi) n'est pas modifié.
  # Environnement test : tout part à l'adresse de test, jamais à l'adresse saisie.
  def forward
    order = find_own_order
    return render json: { error: "Cette commande n'a pas été envoyée ou est annulée." }, status: :unprocessable_entity if order.email_sent_at.blank? || order.cancelled?

    to = sanitize_email_list(params[:to].to_s.tr(";", ","))
    return render json: { error: "Adresse e-mail invalide." }, status: :unprocessable_entity if to.blank?

    test_mode = Api::TestProfilesController.active_profile(session, current_user).present?
    to = Api::TestProfilesController::TEST_RECIPIENT if test_mode
    bcc = ActiveModel::Type::Boolean.new.cast(params[:bcc_me]) && current_user&.email.present? ? current_user.email : nil
    subject = order.sent_subject.presence || "Commande #{order.number}"
    subject = "[TEST] #{subject}" if test_mode && !subject.start_with?("[TEST]")

    OrderMailer.send_order(order, render_order_pdf(order), to: to, bcc: bcc, subject: subject, body: order.sent_body).deliver_now
    render json: { success: true, order_number: order.number, sent_to: to, bcc: bcc, test_mode: test_mode }
  rescue ActiveRecord::RecordNotFound
    render json: { error: "Commande introuvable" }, status: :not_found
  rescue => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  # Commandes actuellement en attente de LA validation de l'utilisateur
  # connecté (il est l'approbateur résolu — voir #create) — alimente l'onglet
  # dédié "Validation de commande" du SPA, plutôt que de compter uniquement
  # sur les liens Approuver/Refuser envoyés par e-mail.
  def pending_approvals
    return render json: [] unless current_user&.email
    orders = Order.where(approver_email: current_user.email, approval_status: "pending_approval")
                  .includes(:supplier, :user).order(created_at: :desc)
    can_see_confidential = current_user.admin? || current_user.effective_can_view_analysis?
    render json: orders.map { |o|
      chantier = o.notes.to_s.match(/Chantier:\s*([^|]+)/)&.captures&.first&.strip || "—"
      confidential = o.supplier&.confidential_pricing?
      masked = confidential && !can_see_confidential
      {
        id:             o.id,
        no:             o.number,
        date:           o.order_date&.strftime("%d.%m.%Y") || o.created_at.strftime("%d.%m.%Y"),
        supplier:       o.supplier&.name,
        chantier:       chantier,
        total:          masked ? 0 : o.total_chf.to_f.round(2),
        confidential:   confidential,
        requester:      o.user&.full_name,
        requesterEmail: o.user&.email
      }
    }
  end

  def approve
    order = Order.find(params[:id])
    return render json: { error: "Vous n'êtes pas l'approbateur de cette commande." }, status: :forbidden unless authorized_approver?(order)
    if order.pending_approval?
      order.update!(approval_status: "approved", status: "approved")
      OrderMailer.approval_approved(order).deliver_now rescue nil
    end
    render json: { success: true }
  rescue ActiveRecord::RecordNotFound
    render json: { error: "Commande introuvable" }, status: :not_found
  end

  def refuse
    order = Order.find(params[:id])
    return render json: { error: "Vous n'êtes pas l'approbateur de cette commande." }, status: :forbidden unless authorized_approver?(order)
    if order.pending_approval?
      order.update!(approval_status: "refused", status: "refused", approval_comment: params[:comment].to_s.strip)
      OrderMailer.approval_refused(order).deliver_now rescue nil
    end
    render json: { success: true }
  rescue ActiveRecord::RecordNotFound
    render json: { error: "Commande introuvable" }, status: :not_found
  end

  # Annule une commande déjà envoyée : prévient le fournisseur par e-mail (il
  # ne doit pas y donner suite) et la marque comme annulée pour que ses
  # chiffres sortent des totaux du reporting/dashboard — elle reste visible
  # dans l'historique complet, juste annotée.
  def cancel
    order = current_user&.admin? ? Order.find(params[:id]) : Order.find_by!(id: params[:id], user: current_user)
    return render json: { error: "Cette commande est déjà annulée." }, status: :unprocessable_entity if order.cancelled?
    order.update!(cancelled_at: Time.current)
    OrderMailer.order_cancelled(order).deliver_now rescue nil
    render json: { success: true, cancelledAt: order.cancelled_at.strftime("%d.%m.%Y %H:%M") }
  rescue ActiveRecord::RecordNotFound
    render json: { error: "Commande introuvable" }, status: :not_found
  end

  private

  # Pièces jointes (base64 envoyées par le navigateur) : max 10 fichiers, 8 Mo
  # chacun, 15 Mo au total, extensions exécutables refusées.
  def save_attachments(order, raw)
    list = Array(raw).first(OrderAttachment::MAX_FILES)
    total = 0
    list.each do |a|
      data = Base64.decode64(a[:data].to_s)
      next if data.empty?
      total += data.bytesize
      raise "Pièces jointes trop volumineuses (15 Mo maximum au total)" if total > OrderAttachment::MAX_TOTAL_BYTES
      order.attachments.create!(
        filename:     OrderAttachment.safe_filename(a[:name]),
        content_type: a[:type].to_s.presence || "application/octet-stream",
        byte_size:    data.bytesize,
        data:         data
      )
    end
  end

  def find_own_order
    current_user&.admin? ? Order.find(params[:id]) : Order.find_by!(id: params[:id], user: current_user)
  end

  def authorized_approver?(order)
    current_user&.admin? || (current_user&.email.present? && order.approver_email == current_user.email)
  end

  # Explains which threshold(s) triggered the approval step, so the
  # confirmation message stays accurate regardless of which one(s) fired.
  def approval_reason_message(limit, supplier, total)
    reasons = []
    if supplier.approval_threshold.present? && total > supplier.approval_threshold.to_f
      reasons << "dépasse le seuil de validation Achats de #{number_with_commas(supplier.approval_threshold)} CHF pour #{supplier.name}"
    end
    reasons << "dépasse le seuil général de #{number_with_commas(GLOBAL_APPROVAL_THRESHOLD)} CHF" if total > GLOBAL_APPROVAL_THRESHOLD
    reasons << "dépasse votre plafond de #{number_with_commas(limit)} CHF" if limit.present? && total > limit.to_f
    "Votre commande " + reasons.join(" et ")
  end

  # Retrouve l'e-mail de l'acheteur responsable d'un catalogue (nom choisi
  # sur la fiche fournisseur, voir Supplier::BUYERS) en le faisant
  # correspondre à un compte utilisateur de même prénom/nom. Si cette
  # personne n'a pas encore de compte, l'appelant se replie sur un admin.
  def resolved_buyer_email(buyer_name)
    return nil if buyer_name.blank?
    first_name, last_name = buyer_name.split(" ", 2)
    User.find_by(first_name: first_name, last_name: last_name)&.email
  end

  # Compares the new order's items against the order it modifies, so the
  # admin notification can show exactly what changed rather than just the
  # fact that *something* changed.
  def build_order_diff(original_order, items)
    original = original_order.order_lines.includes(:product).index_by { |l| l.product.reference }
    new_items = items.index_by { |it| it[:article].to_s }

    added = new_items.except(*original.keys).map { |ref, it|
      { reference: ref, designation: it[:designation].to_s, qty: it[:qty].to_i, prix: it[:prix].to_f }
    }
    removed = original.except(*new_items.keys).map { |ref, line|
      { reference: ref, designation: line.product.name, qty: line.quantity, prix: line.unit_price.to_f }
    }
    changed = (original.keys & new_items.keys).filter_map { |ref|
      line = original[ref]
      it   = new_items[ref]
      next if line.quantity == it[:qty].to_i && line.unit_price.to_f.round(2) == it[:prix].to_f.round(2)
      { reference: ref, designation: it[:designation].to_s,
        old_qty: line.quantity, new_qty: it[:qty].to_i,
        old_prix: line.unit_price.to_f, new_prix: it[:prix].to_f }
    }
    { added: added, removed: removed, changed: changed }
  end

  EMAIL_RE = /\A[^@\s,]+@[^@\s,]+\.[^@\s,]+\z/

  # Comma-separated list of addresses, typed freely by the user before
  # sending: keep only the entries that look like real e-mail addresses
  # (also guards against header-injection via newlines) and drop the rest
  # silently rather than failing the whole send.
  def sanitize_email_list(raw)
    return nil if raw.blank?
    raw.to_s.split(",").map(&:strip).select { |a| a.match?(EMAIL_RE) }.presence&.join(", ")
  end

  def number_with_commas(n)
    n.to_i.to_s.reverse.gsub(/(\d{3})(?=\d)/, "\\1'").reverse
  end
end
