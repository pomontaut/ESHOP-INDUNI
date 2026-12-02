# Règle métier : les chantiers de Nyon (ville « Nyon » ou NPA 1260) relèvent du canton de GENÈVE,
# pas de Vaud. Corrige les chantiers existants (les nouveaux sont corrigés par Chantier#force_geneve_for_nyon).
class SetNyonChantiersToGeneve < ActiveRecord::Migration[8.1]
  class MigrationChantier < ActiveRecord::Base
    self.table_name = "chantiers"
  end

  def up
    MigrationChantier.reset_column_information
    MigrationChantier.find_each do |c|
      next unless Chantier.nyon?(c.ville, c.npa)
      c.update_columns(canton: "GENEVE") unless c.canton == "GENEVE"
    end
  end

  def down
    # Non réversible : l'ancien canton n'est pas conservé.
  end
end
