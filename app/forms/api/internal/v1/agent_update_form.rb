# frozen_string_literal: true

module API
  module Internal
    module V1
      # La demande de modification d'un agent : son adresse, sa civilité et ses rattachements, appliqués à
      # l'état en base. Ce form juge l'identité ; la liste `memberships` (MembershipList) juge les
      # rattachements, sur l'état final.
      #
      # Lu dans le JSON brut : une clé absente ne change rien, une valeur du mauvais type a son motif.
      # Le prénom et le nom sont ignorés, ProConnect les réécrit à chaque connexion.
      class AgentUpdateForm
        include ActiveModel::Validations
        include FieldValidity

        # La borne d'une adresse (RFC 5321) : le format seul n'en pose aucune.
        EMAIL_MAX_LENGTH = 254

        attr_reader :agent, :payload, :membership_list

        validates_with StringValidator, attributes: %i[email civility]
        validate :email_well_formed, :civility_admitted, :memberships_judged

        delegate :creations, :updates, :removals, :organization_entries, :data_stream_entries, to: :membership_list

        def initialize(agent:, memberships:, payload:)
          @agent = agent
          @payload = payload
          @membership_list = MembershipList.new(payload, memberships)
        end

        def email = given?("email") ? normalized_email : agent.email

        def civility = given?("civility") ? @payload["civility"].presence : agent.civility

        def email_changed? = identity_changes.key?(:email)

        # Ce que la demande change à l'identité, avant et après.
        def identity_changes
          {email: [agent.email, email], civility: [agent.civility, civility]}.reject { |_, (before, after)| before == after }
        end

        # Le form et sa liste : un motif sur une ligne refuse toute la demande.
        def rejected? = errors.any? || membership_list.rejected?

        def valid?(context = nil)
          super
          !rejected?
        end

        # La valeur reçue, que les messages citent.
        def read_attribute_for_validation(attribute) = @payload[attribute.to_s]

        # Les motifs reprennent l'imbrication de la requête, enveloppe `agent` en moins.
        def error_details
          details = errors.to_hash
          list = membership_list.error_details
          list.empty? ? details : details.merge(memberships: list)
        end

        private

        def given?(key) = @payload.key?(key)

        def normalized_email
          value = @payload["email"]
          value.is_a?(String) ? Agent.normalize_value_for(:email, value) : value
        end

        # Après StringValidator : une valeur qui n'est pas une chaîne a déjà son motif.
        def email_well_formed
          return unless given?("email") && valid_on?(:email)

          value = email
          if value.blank?
            errors.add(:email, :blank)
          elsif value.length > EMAIL_MAX_LENGTH
            errors.add(:email, :too_long, count: EMAIL_MAX_LENGTH)
          elsif !value.match?(URI::MailTo::EMAIL_REGEXP)
            errors.add(:email, :invalid, value:)
          end
        end

        def civility_admitted
          return unless given?("civility") && valid_on?(:civility)

          value = @payload["civility"]
          errors.add(:civility, :inclusion, value:) if value.present? && !Agent.civilities.key?(value)
        end

        # Comme Rails pour une association : la liste porte ses motifs, rendus sous `memberships`.
        def memberships_judged = membership_list.validate
      end
    end
  end
end
