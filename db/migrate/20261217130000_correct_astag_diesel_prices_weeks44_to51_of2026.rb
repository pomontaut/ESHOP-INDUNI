class CorrectAstagDieselPricesWeeks44To51Of2026 < ActiveRecord::Migration[8.1]
  # Tableau ASTAG/IRU « Dieselpreise 2026 » du 17.12.2026 : valeurs exactes des
  # semaines 44 à 51 (la migration précédente avait des valeurs lues sur la
  # courbe : semaines 47 et 51 à 0.01 près). Upsert complet, idempotent.
  def up
    DieselPrice.upsert_all(
      [
        { week_start: "2026-10-26", price: 2.40 },
        { week_start: "2026-11-02", price: 2.39 },
        { week_start: "2026-11-09", price: 2.34 },
        { week_start: "2026-11-16", price: 2.32 },
        { week_start: "2026-11-23", price: 2.27 },
        { week_start: "2026-11-30", price: 2.23 },
        { week_start: "2026-12-07", price: 2.21 },
        { week_start: "2026-12-14", price: 2.18 }
      ].map { |h| h.merge(created_at: Time.current, updated_at: Time.current) },
      unique_by: :index_diesel_prices_on_week_start
    )
  end

  def down
    # Correction de données uniquement — pas de retour arrière possible.
  end
end
