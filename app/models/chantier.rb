class Chantier < ApplicationRecord
  validates :nom, presence: true

  # Règle métier : les chantiers de Nyon (VD) relèvent du canton de GENÈVE (secteur Genève :
  # contrats fournisseurs, e-mails de commande et frais de livraison par canton). Appliquée à
  # chaque enregistrement, quel que soit le canton choisi dans Admin > Chantiers.
  NYON_NPA = "1260".freeze
  before_validation :force_geneve_for_nyon

  def self.nyon?(ville, npa)
    ville.to_s.unicode_normalize(:nfd).gsub(/\p{Mn}/, "").match?(/\bnyon\b/i) || npa.to_s.strip == NYON_NPA
  end

  # Personnes supplémentaires (plusieurs techniciens, contremaîtres, chefs
  # d'équipe, contacts de réception) en plus de la personne principale.
  has_many :contacts, -> { order(:id) }, class_name: "ChantierContact", dependent: :destroy
  accepts_nested_attributes_for :contacts, allow_destroy: true,
    reject_if: ->(attrs) { attrs["id"].blank? && %w[nom natel email].all? { |k| attrs[k].blank? } }

  def contacts_for(role) = contacts.select { |c| c.role == role }

  # Personne principale + personnes supplémentaires, dédoublonnées.
  def technicien_names  = ([ technicien ] + contacts_for("technicien").map(&:nom)).map { |n| n.to_s.strip }.reject(&:blank?).uniq
  def technicien_emails = ([ email_technicien ] + contacts_for("technicien").map(&:email)).map { |n| n.to_s.strip }.reject(&:blank?).uniq
  # Personnes susceptibles de réceptionner la livraison : contact réception
  # (principal puis supplémentaires), puis tous les contremaîtres et chefs
  # d'équipe (principal + supplémentaires), dédoublonnés par nom. Le champ
  # « contact » du bon de commande reste librement modifiable.
  def delivery_contacts
    list = [ { nom: contact_livraison, telephone: natel_livraison } ]
    list += contacts_for("contact_livraison").map { |c| { nom: c.nom, telephone: c.natel } }
    list << { nom: contremaitre, telephone: natel_contremaitre }
    list += contacts_for("contremaitre").map { |c| { nom: c.nom, telephone: c.natel } }
    list << { nom: chef_equipe, telephone: natel_chef_equipe }
    list += contacts_for("chef_equipe").map { |c| { nom: c.nom, telephone: c.natel } }
    list.each { |c| c[:nom] = c[:nom].to_s.strip; c[:telephone] = c[:telephone].presence }
    list.select { |c| c[:nom].present? }.uniq { |c| c[:nom].downcase }
  end

  # Clés ajoutées au JSON du SPA (/api/me), en plus des champs historiques.
  def team_json
    { techniciens: technicien_names, emailsTechnicien: technicien_emails, contactsLivraison: delivery_contacts }
  end

  # Trois niveaux d'accès possibles à /chantiers (voir User#chantier_access_scope) :
  # admin -> tous les chantiers Induni ; "secteur" -> tous les chantiers du
  # même secteur (BAT GE, GC, etc., voir User::SECTORS) que l'utilisateur ;
  # sinon (défaut) -> uniquement les chantiers où son e-mail est renseigné
  # comme technicien, contremaître ou chef d'équipe.
  # Les chantiers affectés explicitement à l'utilisateur (Admin > Utilisateurs,
  # voir ChantierAssignment) s'ajoutent toujours aux deux premiers niveaux.
  def self.visible_to(user)
    return all if user&.admin?
    return none unless user

    assigned = where(id: ChantierAssignment.where(user_id: user.id).select(:chantier_id))
    # Personnes supplémentaires (Admin > Chantiers > « + ») : leur e-mail donne le même accès.
    via_contact = where(id: ChantierContact.where(role: ChantierContact::ACCESS_ROLES, email: user.email.to_s.downcase).select(:chantier_id))
    assigned = assigned.or(via_contact)

    if user.chantier_access_scope == "secteur" && user.sector.present?
      return where(secteur: user.sector).or(assigned)
    end

    where(email_technicien: user.email)
      .or(where(email_contremaitre: user.email))
      .or(where(email_chef_equipe: user.email))
      .or(assigned)
  end

  # Chantiers où la personne (prénom + nom saisis à la création du compte)
  # figure comme technicien, contremaître ou chef d'équipe. Comparaison sans
  # accents ni casse, quel que soit l'ordre « Prénom Nom » / « NOM Prénom » :
  # tous les mots du prénom et du nom doivent se retrouver dans le champ.
  ROLE_COLUMNS = { "technicien" => "Technicien", "contremaitre" => "Contremaître", "chef_equipe" => "Chef d'équipe" }.freeze

  def self.matching_person(first_name, last_name)
    wanted = name_tokens("#{first_name} #{last_name}")
    return [] if wanted.size < 2

    includes(:contacts).filter_map do |chantier|
      roles = ROLE_COLUMNS.select do |column, _|
        names = [ chantier[column] ] + chantier.contacts_for(column).map(&:nom)
        names.any? do |name|
          have = name_tokens(name)
          have.any? && wanted.all? { |token| have.include?(token) }
        end
      end.values
      { chantier: chantier, roles: roles } if roles.any?
    end
  end

  SEARCH_COLUMNS = %w[
    nom adresse npa ville canton secteur technicien contremaitre chef_equipe conducteur_travaux
    contact_livraison contraintes_acces
  ].freeze

  # Recherche par mots-clés (Admin > Chantiers) : chaque mot saisi doit se
  # retrouver (en début ou à l'intérieur d'un mot, sans accents ni casse) dans
  # le nom, l'adresse, la ville, le NPA ou l'un des contacts du chantier —
  # l'ordre des mots n'a pas d'importance (« vernier halle » = « halle vernier »).
  def self.search(query)
    words = name_tokens(query)
    return order(:nom) if words.empty?

    order(:nom).select do |chantier|
      haystack = name_tokens(SEARCH_COLUMNS.map { |column| chantier[column] }.join(" "))
      words.all? { |word| haystack.any? { |token| token.include?(word) } }
    end
  end

  def self.name_tokens(text)
    I18n.transliterate(text.to_s).downcase.scan(/[a-z0-9]+/)
  end

  private

  def force_geneve_for_nyon
    self.canton = "GENEVE" if self.class.nyon?(ville, npa)
  end
end
