class AddAbacusLibelleToNomenclatureAndCreateProposals < ActiveRecord::Migration[8.0]
  def change
    # Libellé ABACUS (niveau 4) + origine de la ligne : « seed » = classeur Achats (le seed la resynchronise),
    # « agent » = validée à la main dans Nomenclature Induni (jamais supprimée par le seed).
    add_column :nomenclature_entries, :segmentation4, :string
    add_column :nomenclature_entries, :source, :string, null: false, default: "seed"

    create_table :nomenclature_proposals do |t|
      t.string :supplier_name, null: false
      t.string :supplier_reference, null: false
      t.string :supplier_designation
      t.string :price_unit
      t.string :n_compta
      t.string :segmentation1
      t.string :segmentation2
      t.string :segmentation3
      t.string :segmentation4
      t.string :abacus_match, null: false, default: "hors_base" # exacte / proche / hors_base
      t.string :induni_designation
      t.string :reuse_reference # référence INDUNI existante reprise (équivalent déjà numéroté)
      t.string :status, null: false, default: "pending" # pending / validated
      t.string :validated_by
      t.timestamps
    end
    add_index :nomenclature_proposals, [ :supplier_name, :supplier_reference ], unique: true, name: "index_nomenclature_proposals_on_supplier_and_ref"
    add_index :nomenclature_proposals, [ :supplier_name, :status ]
  end
end
