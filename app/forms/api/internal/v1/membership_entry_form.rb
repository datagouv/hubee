# frozen_string_literal: true

module API
  module Internal
    module V1
      # Un élément de `memberships` dans la modification d'un agent : une création (sans `id`), une
      # modification partielle (avec `id`) ou un retrait (`id` et `"_destroy": true`).
      #
      # Lu dans le JSON brut, jamais converti : une valeur du mauvais type a son motif. Une clé absente
      # garde la valeur du rattachement ; une clé à `null` ou vide l'efface quand le champ est facultatif.
      class MembershipEntryForm
        include ActiveModel::Validations
        include MembershipRules

        STRING_ATTRIBUTES = %w[id siret insee_code role job_title phone_number mobile_phone_number].freeze
        BOOLEANS = [true, false].freeze

        attr_reader :membership
        # Le nom que le référentiel donne à l'organisation, posé par sa vérification (Shared::CheckOrganizations).
        attr_accessor :organization_name

        validate :object_given
        validate :strings_given
        validate :destroy_well_formed
        validate :membership_designated
        validate :organization_unchanged, if: :modification?
        validate :creation_complete, if: :creation?
        validate :membership_rules_respected, :all_data_streams_consistent, if: :applied?

        def initialize(attributes:, membership:)
          @object = attributes.is_a?(Hash)
          @attributes = @object ? attributes : {}
          @membership = membership
        end

        def object? = @object

        def removal? = @attributes["_destroy"] == true

        def creation? = object? && !given?("id") && !removal?

        def modification? = given?("id") && !removal? && membership.present?

        # Une création ou une modification d'un rattachement désigné : ce qui se juge sur l'état final.
        def applied? = creation? || modification?

        def id = @attributes["id"]

        def siret = creation? ? @attributes["siret"] : membership&.organization_link&.siret

        def insee_code = creation? ? @attributes["insee_code"] : membership&.organization_link&.insee_code

        def role = given?("role") ? @attributes["role"] : membership&.role

        def data_stream_codes
          return membership&.data_stream_codes.to_a unless data_stream_codes_given?

          MembershipRules.normalize_data_stream_codes(@attributes["data_stream_codes"])
        end

        def job_title = given?("job_title") ? @attributes["job_title"].presence : membership&.job_title

        def phone_number = phone("phone_number")

        def mobile_phone_number = phone("mobile_phone_number")

        def final_state
          {role:, data_stream_codes: data_stream_codes.sort, job_title:, phone_number:, mobile_phone_number:}
        end

        # Ce que la modification change, avant et après ; vide pour un rattachement renvoyé à l'identique.
        def changes
          before = self.class.state_of(membership)
          final_state.filter_map { |key, value| [key, [before[key], value]] if before[key] != value }.to_h
        end

        # Seuls les codes que l'appel ajoute : ceux déjà détenus ont été vérifiés à leur attribution.
        def data_stream_codes_to_verify
          return [] unless applied?

          creation? ? data_stream_codes : data_stream_codes - membership.data_stream_codes
        end

        # Une vérification ne porte que sur des champs valides : les autres ont déjà leur motif.
        def valid_on?(*attributes) = attributes.none? { errors.include?(it) }

        # La valeur reçue, que les messages citent : `_destroy` et `all_data_streams` n'ont pas de lecteur.
        def read_attribute_for_validation(attribute) = @attributes[attribute.to_s]

        def self.state_of(membership)
          {
            role: membership.role, data_stream_codes: membership.data_stream_codes.sort, job_title: membership.job_title,
            phone_number: membership.phone_number, mobile_phone_number: membership.mobile_phone_number
          }
        end

        private

        def given?(key) = @attributes.key?(key)

        def data_stream_codes_given? = given?("data_stream_codes")

        def phone(key)
          return membership&.public_send(key) unless given?(key)

          value = @attributes[key]
          value.is_a?(String) ? Membership.normalize_value_for(:phone_number, value) : value
        end

        def object_given
          errors.add(:base, :not_an_object) unless object?
        end

        def strings_given
          STRING_ATTRIBUTES.each do |attribute|
            value = @attributes[attribute]
            errors.add(attribute, :not_a_string) unless value.nil? || value.is_a?(String)
          end
        end

        # Pas d'`inclusion` : Rails y admet une liste dont chaque élément est dans l'ensemble, [true] compris.
        def destroy_well_formed
          return unless given?("_destroy")

          value = @attributes["_destroy"]
          return errors.add(:_destroy, :inclusion, value:) unless BOOLEANS.include?(value)

          errors.add(:id, :blank) if removal? && !given?("id") && valid_on?(:id)
        end

        # Une modification comme un retrait désigne un rattachement de cet agent. Un `id` nul ne désigne
        # rien : ce n'est ni une création, qui se demande sans `id`, ni un retrait à ignorer.
        def membership_designated
          if given?("id") && id.nil?
            errors.add(:id, :blank)
          elsif id.is_a?(String) && membership.nil?
            errors.add(:id, :unknown)
          end
        end

        # L'organisation ne se modifie pas : on retire le rattachement et on en crée un autre.
        def organization_unchanged
          link = membership.organization_link
          errors.add(:siret, :immutable) if given?("siret") && @attributes["siret"] != link.siret
          errors.add(:insee_code, :immutable) if given?("insee_code") && @attributes["insee_code"] != link.insee_code
        end

        def creation_complete
          errors.add(:siret, :blank) if siret.blank? && valid_on?(:siret)
          errors.add(:insee_code, :blank) if insee_code.blank? && valid_on?(:insee_code)
          errors.add(:data_stream_codes, :missing) unless given?("data_stream_codes")
        end

        # Donner accès à tous les flux se demande explicitement : une liste vidée par erreur ne doit pas
        # ouvrir tous les télédossiers de l'organisation.
        def all_data_streams_consistent
          return unless valid_on?(:data_stream_codes, :role)

          value = @attributes["all_data_streams"]
          if given?("all_data_streams") && !BOOLEANS.include?(value)
            errors.add(:all_data_streams, :inclusion, value:)
          elsif unrestricted? && !already_unrestricted? && value != true
            errors.add(:all_data_streams, :required)
          elsif value == true && !unrestricted?
            errors.add(:all_data_streams, :inconsistent)
          end
        end

        def unrestricted? = role == "local_administrator" && data_stream_codes.empty?

        def already_unrestricted? = membership.present? && membership.local_administrator? && membership.data_stream_codes.empty?
      end
    end
  end
end
