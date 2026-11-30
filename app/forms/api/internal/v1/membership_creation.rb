# frozen_string_literal: true

module API
  module Internal
    module V1
      # Un élément de `memberships` sans `id` : la création d'un rattachement. Comme à l'enregistrement,
      # l'organisation, le rôle et les codes de flux y sont obligatoires.
      class MembershipCreation < DesiredMembership
        # Le nom que le référentiel donne à l'organisation, posé par sa vérification (Shared::CheckOrganizations).
        attr_accessor :organization_name

        validates_with StringValidator, attributes: STRING_ATTRIBUTES
        validate :creation_complete
        validates_with MembershipRulesValidator
        validate :all_data_streams_consistent

        def siret = @attributes["siret"]

        def insee_code = @attributes["insee_code"]

        # Aucun code n'est encore accordé : tous se vérifient.
        def data_stream_codes_to_verify = data_stream_codes

        private

        # Absente, la liste est refusée (`missing`) : la croire vide donnerait tous les flux à un
        # administrateur local.
        def creation_complete
          errors.add(:siret, :blank) if siret.blank? && valid_on?(:siret)
          errors.add(:insee_code, :blank) if insee_code.blank? && valid_on?(:insee_code)
          errors.add(:data_stream_codes, :missing) unless data_stream_codes_given?
        end
      end
    end
  end
end
