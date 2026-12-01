# Assistant d'aide et d'assistance technique (chat « 💬 Aide »). Environnement test « Développement »
# uniquement pour l'instant ; limité à 40 messages par heure et par utilisateur.
class Api::HelpController < ApplicationController
  skip_before_action :verify_authenticity_token
  before_action :require_dev_mode
  RATE_LIMIT = 40

  def chat
    text = params[:message].to_s.strip[0, 2000]
    return render(json: { error: "Message vide." }, status: :unprocessable_entity) if text.blank?
    return render(json: { error: "Trop de messages : réessayez dans une heure ou contactez le support." }, status: :too_many_requests) if rate_limited?

    res = HelpAssistant.new(current_user, screen: params[:screen]).reply(text, history: params[:history])
    render json: { reply: res.reply, ticket_sent: res.ticket_sent, brain: HelpAssistant.available? }
  end

  def ticket
    summary = params[:summary].to_s.strip
    return render(json: { error: "Décrivez votre problème." }, status: :unprocessable_entity) if summary.blank?
    return render(json: { error: "Trop de messages : réessayez plus tard." }, status: :too_many_requests) if rate_limited?

    HelpAssistant.new(current_user, screen: params[:screen]).send_ticket(summary, params[:details], params[:history])
    render json: { ok: true }
  rescue StandardError => e
    Rails.logger.warn("Api::HelpController#ticket: #{e.class} #{e.message}")
    render json: { error: "Envoi impossible pour le moment." }, status: :bad_gateway
  end

  private

  def rate_limited?
    key = "help_rate/#{current_user.id}/#{Time.current.strftime('%Y%m%d%H')}"
    count = Rails.cache.increment(key, 1, expires_in: 1.hour)
    count ||= (Rails.cache.write(key, 1, expires_in: 1.hour) && 1)
    count.to_i > RATE_LIMIT
  end

  def require_dev_mode
    return if Api::TestProfilesController.dev_mode?(session, current_user)
    render json: { error: "Réservé à l'environnement test." }, status: :forbidden
  end
end
