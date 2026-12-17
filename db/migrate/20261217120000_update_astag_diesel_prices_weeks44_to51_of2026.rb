class UpdateAstagDieselPricesWeeks44To51Of2026 < ActiveRecord::Migration[8.1]
  # Tableau hebdomadaire ASTAG/IRU 2026 mis à jour au 17.12.2026 : semaines 44 à
  # 51 (lundis 26.10 à 14.12.2026). Valeurs relevées sur la courbe du tableau
  # (image), à ±0.01 CHF/l près : à corriger si ASTAG publie les chiffres exacts.
  def up
    DieselPrice.upsert_all(
      [
        { week_start: "2026-10-26", price: 2.40 },
        { week_start: "2026-11-02", price: 2.39 },
        { week_start: "2026-11-09", price: 2.34 },
        { week_start: "2026-11-16", price: 2.31 },
        { week_start: "2026-11-23", price: 2.27 },
        { week_start: "2026-11-30", price: 2.23 },
        { week_start: "2026-12-07", price: 2.21 },
        { week_start: "2026-12-14", price: 2.17 }
      ].map { |h| h.merge(created_at: Time.current, updated_at: Time.current) },
      unique_by: :index_diesel_prices_on_week_start
    )
  end

  def down
    # Correction de données uniquement — pas de retour arrière possible.
  end
end
