# Temps estimé d'un enlèvement (aller + chargement + retour) pour le panier.
# Environnement test « Développement » uniquement. L'adresse du chantier est
# relue en base (chantiers visibles de l'utilisateur), jamais prise du navigateur.
class Api::PickupEstimatesController < ApplicationController
  before_action :require_dev_mode

  def show
    supplier = Supplier.find_by(name: params[:supplier].to_s)
    return render json: { error: "Fournisseur inconnu." }, status: :not_found unless supplier
    chantier = Chantier.visible_to(current_user).find_by(nom: params[:chantier].to_s)
    return render json: { error: "Choisissez d'abord un chantier." }, status: :unprocessable_entity unless chantier

    site = [ chantier.adresse, [ chantier.npa, chantier.ville ].compact_blank.join(" ") ].compact_blank.join(", ")
    render json: PickupEstimate.call(depot_address: supplier.pickup_address, chantier_address: site)
  rescue PickupEstimate::Error => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  private

  def require_dev_mode
    return if Api::TestProfilesController.dev_mode?(session, current_user)
    render json: { error: "Réservé à l'environnement test." }, status: :forbidden
  end
end
