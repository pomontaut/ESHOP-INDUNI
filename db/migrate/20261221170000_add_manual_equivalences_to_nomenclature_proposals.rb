class AddManualEquivalencesToNomenclatureProposals < ActiveRecord::Migration[8.0]
  def change
    # Équivalences libres : liens ajoutés à la main, suggestions de l'agent écartées, article sorti de son groupe.
    add_column :nomenclature_proposals, :manual_links, :text
    add_column :nomenclature_proposals, :excluded_links, :text
    add_column :nomenclature_proposals, :solo, :boolean, null: false, default: false
  end
end
