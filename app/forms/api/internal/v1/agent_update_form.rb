# frozen_string_literal: true

module API
  module Internal
    module V1
      # La correction de l'adresse et de la civilité d'un agent, et de ses rattachements. Prénom et nom
      # n'en font pas partie : le fournisseur d'identité les réécrit à chaque connexion. Ce form juge
      # l'identité ; la liste `memberships`, reçue brute, juge les rattachements.
      class AgentUpdateForm
        include ActiveModel::Model
        include ActiveModel::Attributes
        include ActiveModel::Attributes::Normalization

        CORRECTABLE_ATTRIBUTES = %i[email civility].freeze

        # `membership_changes` : nil sans la clé `memberships`, et rien des rattachements ne change.
        attr_reader :agent, :membership_changes

        attribute :email, :string
        attribute :civility, :string

        # Les normalisations de l'enregistrement : la valeur vérifiée est celle qui sera écrite et cherchée.
        normalizes :email, with: ->(email) { Agent.normalize_value_for(:email, email) }
        # Une chaîne vide vaut absence : elle efface la civilité.
        normalizes :civility, with: ->(civility) { civility.presence }

        # Une clé absente ne change rien, alors qu'une clé à `null` efface : seule la liste des clés reçues
        # les sépare, car les deux valent nil. Elle ne retient que les champs corrigeables.
        # 254 : la borne d'une adresse (RFC 5321) ; le format seul n'en pose aucune.
        validates :email, presence: true, format: {with: URI::MailTo::EMAIL_REGEXP, allow_blank: true}, length: {maximum: 254}, if: -> { given?(:email) }
        validates :civility, inclusion: {in: Agent.civilities.keys}, allow_nil: true
        validate :memberships_valid, if: :membership_changes

        def initialize(agent:, **attributes)
          @agent = agent
          @given = attributes.keys.map(&:to_sym) & CORRECTABLE_ATTRIBUTES
          # Une clé à `null` n'est pas absente : la liste la refuse comme toute autre non-liste.
          @membership_changes = MembershipChanges.new(attributes[:memberships], agent.memberships.to_a) if attributes.key?(:memberships)
          super(**attributes.slice(*CORRECTABLE_ATTRIBUTES))
        end

        # Les champs reçus dont la valeur normalisée diffère de celle de l'agent : `{champ: [avant, après]}`.
        def changes
          @given.to_h { [it, [agent.public_send(it), public_send(it)]] }.reject { |_, (before, after)| before == after }
        end

        def email_changed? = changes.key?(:email)

        # Une vérification ne porte que sur des champs valides : les autres ont déjà leur motif.
        def valid_on?(*attributes) = attributes.none? { errors.include?(it) }

        # À lire sur un form validé, comme les codes de flux.
        def organizations_to_verify = membership_changes ? membership_changes.organizations_to_verify : []

        def data_stream_codes_to_verify = membership_changes ? membership_changes.data_stream_codes_to_verify : []

        # Les motifs reprennent l'imbrication du payload, enveloppe `agent` en moins. Ceux des rattachements
        # sont lus sur la liste, qui les porte.
        def error_details
          # Le marqueur `membership_changes: invalid` ne fait que résumer la liste : ce n'est pas un motif.
          details = errors.to_hash.except(:membership_changes)
          membership_details = membership_changes&.error_details || {}
          membership_details.empty? ? details : details.merge(memberships: membership_details)
        end

        private

        def given?(attribute) = @given.include?(attribute)

        # Comme Rails pour une association : la demande ne tient pas si sa liste ne tient pas. Le motif
        # `invalid` ne fait que le dire, la liste porte les siens.
        def memberships_valid
          errors.add(:membership_changes, :invalid) if membership_changes.invalid?
        end
      end
    end
  end
end
