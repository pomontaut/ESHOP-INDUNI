# Adresse du dépôt où l'on vient chercher la marchandise (enlèvement) : distincte
# de l'adresse du siège du fournisseur. Sert à estimer le temps aller-retour.
class AddDepotAddressToSuppliers < ActiveRecord::Migration[8.0]
  def change
    add_column :suppliers, :depot_address, :text
  end
end
