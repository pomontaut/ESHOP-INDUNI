# Assistant vocal (environnement test « Développement » uniquement) : phrase dictée -> actions (VoiceAssistant).
# Le navigateur exécute les actions ; aucune donnée de prix ni de commande n'est lue ici. 120 phrases/heure/utilisateur.
class Api::VoiceController < ApplicationController
  skip_before_action :verify_authenticity_token
  before_action :require_dev_mode
  RATE_LIMIT = 120

  def interpret
    text = params[:text].to_s.strip[0, 600]
    return render(json: { error: "Phrase vide." }, status: :unprocessable_entity) if text.blank?
    return render(json: { error: "Trop de commandes vocales : réessayez dans une heure." }, status: :too_many_requests) if rate_limited?

    ctx = { cart_supplier: params[:cart_supplier].to_s[0, 60].presence, has_results: params[:has_results].to_s == "true" }
    res = VoiceAssistant.new.interpret(text, ctx)
    render json: { actions: res.actions, brain: res.brain }
  end

  private

  def require_dev_mode
    return if Api::TestProfilesController.dev_mode?(session, current_user)

    render json: { error: "Réservé à l'environnement test (Développement)." }, status: :forbidden
  end

  def rate_limited?
    key = "voice_rate/#{current_user.id}/#{Time.current.strftime('%Y%m%d%H')}"
    count = Rails.cache.increment(key, 1, expires_in: 1.hour)
    count ||= (Rails.cache.write(key, 1, expires_in: 1.hour) && 1)
    count.to_i > RATE_LIMIT
  end
end
