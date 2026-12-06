# frozen_string_literal: true

# Rattachement d'un agent à une organisation. Accordé délibérément, par un producteur
# externe (API) ou par un administrateur local (portail).
class Membership < ApplicationRecord
  # === Constants ===
  # 51 codes en production au 26/10/2026 : la borne arrête un appel abusif.
  MAX_DATA_STREAM_CODES = 100

  # === Associations ===
  belongs_to :agent
  belongs_to :organization_link
  # Pas de `dependent:` — la cascade est portée par la base. `autosave` : les habilitations remplacées
  # (data_stream_codes=) s'écrivent avec le rattachement, les retirées comprises.
  has_many :data_stream_accesses, autosave: true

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
  # l'agent (voir les callbacks), sans quoi deux rattachements simultanés ne se verraient pas. Jugé à la
  # création seulement : l'organisation d'un rattachement enregistré ne change pas, et des rattachements
  # antérieurs à la règle qui partagent un SIRET ne bloquent pas la modification d'un autre champ.
  validate :one_membership_per_siret, on: :create

  # Un membre a toujours au moins une habilitation : aucun chemin de la V2 n'en laisse un sans. Un
  # administrateur local sans habilitation voit tous les flux.
  validate :member_habilitated

  validate :data_stream_codes_well_formed

  # === Callbacks ===
  # Les validations tournent dans la transaction de l'enregistrement : le verrou fait attendre tout autre
  # rattachement du même agent jusqu'à sa fin, et `one_membership_per_siret` le voit alors. Appelé hors
  # transaction (une validation seule), il est relâché aussitôt, sans effet. L'agent inséré par
  # `save_with_agent!` n'est visible d'aucune autre : rien à attendre. `previously_new_record?` ne
  # suffit pas à l'exempter : il survit au commit, et l'agent créé par une transaction antérieure est
  # visible de toutes.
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

  # Ce qui désigne le rattachement dans une trace, même après la suppression de l'agent : l'adresse et
  # l'organisation.
  def event_subject = {email: agent.email, siret: organization_link.siret, insee_code: organization_link.insee_code}

  # Les codes des flux habilités, tels que le rattachement les écrira : sans ceux que data_stream_codes=
  # vient de retirer. `map` et non `pluck` : lit l'association si elle est préchargée.
  def data_stream_codes = data_stream_accesses.reject(&:marked_for_destruction?).map(&:data_stream_code)

  # Les codes enregistrés, ceux que data_stream_codes= retire compris : l'état avant une modification.
  def persisted_data_stream_codes = data_stream_accesses.select(&:persisted?).map(&:data_stream_code)

  # Remplace les habilitations, comme les `*_ids=` de Rails mais par différence : les accès conservés
  # restent, les retirés sont détruits (oubliés s'ils n'étaient pas encore écrits) et les ajoutés créés à
  # l'enregistrement du rattachement, qui juge
  # le rôle sur les codes finaux. Normalisés avant le dédoublonnage : deux formes d'un même code
  # passeraient sinon la validation d'unicité, qui ne compare qu'à la base, et heurteraient l'index.
  # Une chaîne vide est la case cachée d'un formulaire, écartée. Ce qui n'est pas une liste de chaînes
  # est refusé à la validation plutôt que converti : `nil` deviendrait `[]`, tous les flux pour un
  # administrateur local.
  def data_stream_codes=(codes)
    @refused_data_stream_codes = !(codes.is_a?(Array) && codes.all?(String))
    return if @refused_data_stream_codes

    wanted = codes.compact_blank.map { DataStreamAccess.normalize_value_for(:data_stream_code, it) }.uniq
    unwanted = data_stream_accesses.reject { wanted.include?(it.data_stream_code) }
    unwanted.each { it.new_record? ? data_stream_accesses.delete(it) : it.mark_for_destruction }
    (wanted - data_stream_accesses.map(&:data_stream_code)).each { data_stream_accesses.build(data_stream_code: it) }
  end

  # Une liste refusée ne change rien en mémoire : sans quoi l'agent, qui n'examine que ses rattachements
  # changés, ne validerait pas celui-ci, et la demande passerait sans son motif.
  def changed_for_autosave? = super || @refused_data_stream_codes == true

  private

  # Une requête à part, jamais `agent.lock!`, qui relirait l'agent : écrit par l'agent (attributs
  # imbriqués), il porte des changements en mémoire que la relecture effacerait. Un agent supprimé
  # entre-temps lève RecordNotFound, comme la relecture.
  def lock_agent = Agent.lock.select(:id).find(agent_id)

  def member_habilitated
    return if @refused_data_stream_codes

    errors.add(:data_stream_codes, :required_for_member) if member? && data_stream_codes.empty?
  end

  # Au-delà de la borne, les codes ne sont pas examinés un à un : le motif ne les cite pas tous.
  def data_stream_codes_well_formed
    codes = data_stream_codes
    if @refused_data_stream_codes
      errors.add(:data_stream_codes, :not_a_list)
    elsif codes.size > MAX_DATA_STREAM_CODES
      errors.add(:data_stream_codes, :too_many, count: MAX_DATA_STREAM_CODES)
    else
      codes.grep_v(DataStreamCode::FORMAT).each { errors.add(:data_stream_codes, :invalid_code, code: it) }
    end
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
  #
  # Écrits par l'agent (attributs imbriqués), les rattachements d'une même écriture se jugent sur son
  # état final : un rattachement qu'elle retire ne compte plus, et deux qu'elle crée, que la base ne voit
  # pas encore, se comparent entre eux, le motif allant au second.
  def one_membership_per_siret
    return if agent_id.blank? || organization_link.nil? || errors.of_kind?(:agent_id, :taken)

    clash = self.class.joins(:organization_link)
      .where(agent_id:, organization_links: {siret: organization_link.siret})
      .where.not(id: [id, *leaving_siblings.map(&:id)].compact)
      .where.not(organization_link_id: organization_link.id)
    return errors.add(:organization_link, :siret_already_attached) if clash.exists?

    refuse_new_sibling_on_same_siret
  end

  def refuse_new_sibling_on_same_siret
    sibling = earlier_new_siblings.find { it.organization_link&.siret == organization_link.siret }
    return if sibling.nil?

    # Deux liens non enregistrés ne sont jamais égaux pour ActiveRecord : le code INSEE les compare.
    if sibling.organization_link.insee_code == organization_link.insee_code
      errors.add(:agent_id, :taken, value: agent_id)
    else
      errors.add(:organization_link, :siret_already_attached)
    end
  end

  # Les rattachements de l'agent tels que l'écriture en cours les tient en mémoire.
  def siblings = agent.association(:memberships).target

  def leaving_siblings = siblings.select(&:marked_for_destruction?)

  def earlier_new_siblings = siblings.take_while { !it.equal?(self) }.select(&:new_record?)
end
