# frozen_string_literal: true

# Rattachement d'un agent à une organisation. Accordé délibérément, par un producteur
# externe (API) ou par un administrateur local (portail).
class Membership < ApplicationRecord
  # === Associations ===
  belongs_to :agent
  belongs_to :organization_link
  # Pas de `dependent:` — la cascade est portée par la base.
  has_many :data_stream_accesses

  # === Enums ===
  # `validate: true` fait d'une valeur inconnue une erreur de validation là où Rails
  # lèverait une ArgumentError dès l'affectation.
  enum :role, {member: "member", local_administrator: "local_administrator"}, validate: true

  # === Normalisations ===
  normalizes :phone_number, :mobile_phone_number, with: ->(value) { PhoneNumber.normalize(value) }

  # === Validations ===
  validates :agent_id, uniqueness: {scope: :organization_link_id}

  # Ce que la normalisation n'a pas su mettre en forme est rejeté, pas effacé : l'import
  # reçoit une erreur et peut réessayer sans le numéro plutôt que de perdre l'agent.
  validates :phone_number, :mobile_phone_number, format: {with: PhoneNumber::E164_FORMAT}, allow_nil: true
  validates :job_title, length: {maximum: 255}

  # L'invariant traverse une jointure, aucun index ne peut le tenir : validation seule. Tout écrivain
  # verrouille donc la ligne de l'agent avant de le rattacher (cf. Hubee::Shared::RegisterAgent), sans quoi
  # deux rattachements simultanés ne se verraient pas.
  validate :one_membership_per_siret

  # === Méthodes d'instance ===
  # Les codes des flux habilités. `map` et non `pluck` : lit l'association si elle est
  # préchargée.
  def data_stream_codes = data_stream_accesses.map(&:data_stream_code)

  # Remplace les habilitations, comme les `*_ids=` de Rails : sur un rattachement neuf, elles sont
  # validées et écrites avec lui. Sur un rattachement enregistré, Rails détacherait aussitôt les
  # anciennes, ce que la clé non nulle refuse : sa modification passe par son propre chemin.
  # Normalisés avant le dédoublonnage : deux formes d'un même code passeraient sinon la validation
  # d'unicité, qui ne compare qu'à la base, et heurteraient l'index.
  def data_stream_codes=(codes)
    raise ArgumentError, "les habilitations d'un rattachement enregistré ne se remplacent pas ici" if persisted?

    self.data_stream_accesses = Array(codes).compact_blank
      .map { DataStreamAccess.normalize_value_for(:data_stream_code, it) }.uniq
      .map { DataStreamAccess.new(data_stream_code: it) }
  end

  private

  # ProConnect n'atteste que le SIRET : deux rattachements le partageant seraient
  # indépartageables à la connexion.
  def one_membership_per_siret
    return if agent_id.blank? || organization_link.nil?

    clash = self.class.joins(:organization_link)
      .where(agent_id:, organization_links: {siret: organization_link.siret})
      .where.not(id: id)
    errors.add(:organization_link, :siret_already_attached) if clash.exists?
  end
end
