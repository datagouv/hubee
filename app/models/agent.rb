# frozen_string_literal: true

class Agent < ApplicationRecord
  # === Constants ===
  # La borne d'une adresse (RFC 5321) : le format seul n'en pose aucune.
  EMAIL_MAX_LENGTH = 254

  # === Associations ===
  # Écrits aussi par l'agent (attributs imbriqués), d'un seul enregistrement : un motif désigne le
  # rattachement par sa position dans les attributs reçus, seul repère d'un rattachement à créer.
  has_many :memberships, dependent: :destroy, index_errors: :nested_attributes_order
  has_many :organization_links, through: :memberships

  accepts_nested_attributes_for :memberships, allow_destroy: true

  # === Enums ===
  # Liste fermée sans type PostgreSQL derrière (contrairement au rôle du rattachement) :
  # une civilité fausse est un défaut d'affichage, pas un privilège usurpé
  enum :civility, {mr: "mr", ms: "ms"}, prefix: true, validate: {allow_nil: true}

  # === Normalisations ===
  # Les fournisseurs d'identité ne garantissent pas la casse : sans ça, un agent enrôlé
  # en « Alice.Martin@… » serait refusé s'il se présente en « alice.martin@… ».
  # `normalizes` s'applique aussi aux arguments des méthodes de recherche.
  normalizes :email, with: ->(email) { email.strip.downcase }

  # === Validations ===
  # Nul tant que l'agent n'a pas ouvert sa première session : c'est ProConnect qui
  # l'attribue à la connexion. Un agent enrôlé existe donc avant d'en avoir un.
  validates :provider_sub, uniqueness: true, allow_nil: true

  # L'adresse résout l'agent à la connexion : partagée par deux agents, la résolution
  # en désignerait un au hasard. Toujours normalisée, donc comparable telle quelle.
  validates :email, presence: true, uniqueness: true,
    format: {with: URI::MailTo::EMAIL_REGEXP, allow_blank: true}, length: {maximum: EMAIL_MAX_LENGTH}

  # Un agent garde au moins un rattachement : pour retirer tout accès, on le supprime. Jugé sur un retrait
  # seulement : un agent nouveau est enregistré avant son premier rattachement (Membership#save_with_agent!).
  validate :memberships_kept

  private

  # Sur tous les rattachements, pas seulement ceux que les attributs imbriqués ont chargés : Rails ne lit
  # que ceux que la demande cite. Le chargement garde les objets en mémoire, et leur marque.
  def memberships_kept
    return unless association(:memberships).target.any?(&:marked_for_destruction?)

    errors.add(:memberships, :at_least_one) if memberships.all?(&:marked_for_destruction?)
  end
end
