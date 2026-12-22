class AddProposedDesignationToNomenclatureProposals < ActiveRecord::Migration[8.0]
  # Désignation initiale de l'agent, avant correction par l'administrateur : sert à apprendre la correction
  # (NomenclatureAgent::DesignationLearner) et à ne jamais écraser une désignation déjà corrigée à la main.
  def change
    add_column :nomenclature_proposals, :proposed_designation, :string
  end
end
