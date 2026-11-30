# frozen_string_literal: true

module API
  module Internal
    module V1
      # Un élément de `memberships` qui décrit l'état voulu d'un rattachement : une création
      # (MembershipCreation) ou une modification (MembershipUpdate). Les deux sont jugées par les règles de
      # l'enregistrement (MembershipRules), sur l'état final.
      #
      # Lu dans le JSON brut, jamais converti : une valeur du mauvais type a son motif. Une clé absente garde
      # la valeur actuelle (aucune pour une création) ; une clé à `null` ou vide efface un champ facultatif.
      #
      # Chaque sous-classe déclare toutes ses validations, dans l'ordre : ses règles propres d'abord, car
      # celles du rattachement lisent valid_on? sur leurs champs.
      class DesiredMembership
        include ActiveModel::Validations
        include MembershipRules

        STRING_ATTRIBUTES = %w[siret insee_code role job_title phone_number mobile_phone_number].freeze

        def initialize(attributes)
          @attributes = attributes
        end

        def role = given?("role") ? @attributes["role"] : current(:role)

        def data_stream_codes
          return current(:data_stream_codes).to_a unless data_stream_codes_given?

          MembershipRules.normalize_data_stream_codes(@attributes["data_stream_codes"])
        end

        def job_title = given?("job_title") ? @attributes["job_title"].presence : current(:job_title)

        def phone_number = phone("phone_number")

        def mobile_phone_number = phone("mobile_phone_number")

        def final_state
          {role:, data_stream_codes: data_stream_codes.sort, job_title:, phone_number:, mobile_phone_number:}
        end

        # Une vérification ne porte que sur des champs valides : les autres ont déjà leur motif.
        def valid_on?(*attributes) = attributes.none? { errors.include?(it) }

        # La valeur reçue, que les messages citent : `all_data_streams` n'a pas de lecteur.
        def read_attribute_for_validation(attribute) = @attributes[attribute.to_s]

        # L'état d'un rattachement en base, sous la forme de final_state : l'avant d'une trace.
        def self.state_of(membership)
          {
            role: membership.role, data_stream_codes: membership.data_stream_codes.sort, job_title: membership.job_title,
            phone_number: membership.phone_number, mobile_phone_number: membership.mobile_phone_number
          }
        end

        private

        def given?(key) = @attributes.key?(key)

        def data_stream_codes_given? = given?("data_stream_codes")

        # La valeur que garde une clé absente : celle du rattachement modifié, aucune pour une création.
        def current(_attribute) = nil

        # Un administrateur local qui a déjà accès à tous les flux n'a pas à le confirmer de nouveau.
        def already_unrestricted? = false

        def phone(key)
          return current(key.to_sym) unless given?(key)

          value = @attributes[key]
          value.is_a?(String) ? Membership.normalize_value_for(:phone_number, value) : value
        end

        def strings_given
          STRING_ATTRIBUTES.each do |attribute|
            value = @attributes[attribute]
            errors.add(attribute, :not_a_string) unless value.nil? || value.is_a?(String)
          end
        end

        # Donner accès à tous les flux se demande explicitement : une liste vidée par erreur ne doit pas
        # ouvrir tous les télédossiers de l'organisation.
        def all_data_streams_consistent
          return unless valid_on?(:data_stream_codes, :role)

          value = @attributes["all_data_streams"]
          if given?("all_data_streams") && ![true, false].include?(value)
            errors.add(:all_data_streams, :inclusion, value:)
          elsif unrestricted? && !already_unrestricted? && value != true
            errors.add(:all_data_streams, :required)
          elsif value == true && !unrestricted?
            errors.add(:all_data_streams, :inconsistent)
          end
        end

        def unrestricted? = role == "local_administrator" && data_stream_codes.empty?
      end
    end
  end
end
