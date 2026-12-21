class AddDescriptifToNomenclature < ActiveRecord::Migration[8.0]
  # Descriptif de l'article (modifiable par l'administrateur dans l'agent nomenclature), repris à la validation.
  def change
    add_column :nomenclature_proposals, :descriptif, :text
    add_column :nomenclature_entries, :descriptif, :text
  end
end
