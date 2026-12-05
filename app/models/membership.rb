# frozen_string_literal: true

# Rattachement d'un agent à une organisation. Accordé délibérément, par un producteur
# externe (API) ou par un administrateur local (portail).
class Membership < ApplicationRecord
  # === Associations ===
  belongs_to :agent
  belongs_to :organization_link
  # Pas de `dependent:` — la cascade est portée par la base.
  has_many :data_stream_accesses

  # === Attributs ===
  # Un rattachement ne change ni de personne ni d'organisation : on en retire un, on en crée un autre.
  attr_readonly :agent_id, :organization_link_id
  delegate :email, to: :agent, allow_nil: true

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

  # L'invariant traverse une jointure, aucun index ne peut le tenir : validation seule, sous le verrou de
  # l'agent (voir les callbacks), sans quoi deux rattachements simultanés ne se verraient pas.
  validate :one_membership_per_siret

  # Un membre a toujours au moins une habilitation : aucun chemin de la V2 n'en laisse un sans. Un
  # administrateur local sans habilitation voit tous les flux.
  validate :member_habilitated

  # === Callbacks ===
  # Les validations tournent dans la transaction de l'enregistrement : le verrou fait attendre tout autre
  # rattachement du même agent jusqu'à sa fin, et `one_membership_per_siret` le voit alors. Appelé hors
  # transaction (une validation seule), il est relâché aussitôt, sans effet. L'agent inséré par
  # `save_with_agent!` n'est visible d'aucune autre : rien à attendre, et le verrou, qui le relit, lui
  # ôterait `previously_new_record?`. Ce drapeau seul ne suffit pas à l'exempter : il survit au commit, et
  # l'agent créé par une transaction antérieure est visible de toutes.
  before_validation :lock_agent, on: :create, if: -> { agent&.persisted? && !agent.equal?(@inserted_agent) }

  # === Méthodes d'instance ===
  # L'adresse désigne l'agent : connu, il est rattaché tel quel ; inconnu, il naît de l'adresse seule.
  # `normalizes` d'Agent s'applique aussi à la recherche : casse et espaces n'en créent pas un second.
  # Sur un rattachement enregistré, `attr_readonly` refuse le changement de personne.
  def email=(email)
    self.agent = Agent.find_or_initialize_by(email:)
  end

  # Un agent est unique par son adresse, même quand deux ajouts simultanés font naître la même : le
  # second rattache l'agent du premier, relu par l'adresse. L'index le révèle si le premier n'a pas
  # commité, la validation sinon ; le point de sauvegarde garde utilisable la transaction englobante.
  # Lève comme `save!` sur toute autre invalidité. L'agent né de cet enregistrement le dit par
  # `previously_new_record?`, ce que les traces de l'appelant reprennent.
  def save_with_agent!
    transaction do
      save_new_agent if agent&.new_record?
      save!
    end
  end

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

  def lock_agent = agent.lock!

  def member_habilitated
    errors.add(:data_stream_codes, :required_for_member) if member? && data_stream_codes.empty?
  end

  def save_new_agent
    transaction(requires_new: true) { agent.save! }
    @inserted_agent = agent
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid => e
    raise if e.is_a?(ActiveRecord::RecordInvalid) && !e.record.errors.of_kind?(:email, :taken)

    self.agent = Agent.find_by!(email: agent.email)
  end

  # ProConnect n'atteste que le SIRET : deux rattachements le partageant seraient
  # indépartageables à la connexion. La même organisation relève de l'unicité : un seul motif.
  def one_membership_per_siret
    return if agent_id.blank? || organization_link.nil?

    clash = self.class.joins(:organization_link)
      .where(agent_id:, organization_links: {siret: organization_link.siret})
      .where.not(id: id)
      .where.not(organization_link_id: organization_link.id)
    errors.add(:organization_link, :siret_already_attached) if clash.exists?
  end
end
