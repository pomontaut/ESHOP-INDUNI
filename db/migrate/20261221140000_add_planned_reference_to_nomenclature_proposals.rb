class AddPlannedReferenceToNomenclatureProposals < ActiveRecord::Migration[8.0]
  def change
    # N° INDUNI « prévu » : réservé dès la proposition (affiché à l'administrateur), confirmé à la validation.
    add_column :nomenclature_proposals, :planned_reference, :string
    add_index :nomenclature_proposals, :planned_reference
  end
end
