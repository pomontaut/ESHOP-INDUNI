class RemoveHgc500000317318319 < ActiveRecord::Migration[8.0]
  # Suppression des articles HG COMMERCIALE 500000317, 500000318 et 500000319 (distanceurs Constri). Si déjà commandés
  # (clé étrangère order_lines), ils sont conservés mais retirés du catalogue (sans famille).
  REFERENCES = %w[500000317 500000318 500000319].freeze

  def up
    hgc = Supplier.find_by(name: "HG COMMERCIALE")
    return unless hgc

    scope = Product.where(supplier_id: hgc.id, reference: REFERENCES)
    ordered_ids = OrderLine.where(product_id: scope.select(:id)).distinct.pluck(:product_id)
    scope.where.not(id: ordered_ids).delete_all
    Product.where(id: ordered_ids).update_all(famille: nil, sous_famille: nil, sous_sous_famille: nil)
  end

  def down
    # Non réversible : no-op délibéré.
  end
end
