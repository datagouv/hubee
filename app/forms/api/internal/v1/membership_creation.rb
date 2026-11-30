# frozen_string_literal: true

module API
  module Internal
    module V1
      # Un élément sans `id` de la liste `memberships` : la création d'un rattachement. Comme à
      # l'enregistrement d'un agent, l'organisation, le rôle et les codes de flux y sont obligatoires.
      class MembershipCreation
        include ActiveModel::Model
        include ActiveModel::Attributes
        include ActiveModel::Attributes::Normalization
        include MembershipFields

        validate :destroy_existing
        validates :siret, :insee_code, presence: true
        validates :siret, format: {with: OrganizationLink::SIRET_FORMAT, allow_blank: true}
        # La base donne « member » par défaut : seul ce contrôle empêche un rôle oublié d'en devenir un.
        validates :role, presence: true, inclusion: {in: Membership.roles.keys, allow_blank: true}
        validate :data_stream_codes_required
        validate :all_data_streams_confirmed, :member_habilitated

        # Les clés hors du contrat sont ignorées, comme pour l'agent.
        def initialize(attributes = {})
          super(**attributes.slice(*ACCEPTED_KEYS))
        end

        def resulting_role = role

        def resulting_data_stream_codes = data_stream_codes

        def organization_key = [siret, insee_code]

        # À lire sur un form validé. Tous les codes reçus : aucun n'est encore accordé.
        def data_stream_codes_to_verify = valid_on?(:data_stream_codes) ? data_stream_codes : []

        private

        # Il n'y a pas d'état actuel qui vaudrait déjà confirmation.
        def already_grants_all_data_streams? = false

        # Sans `id`, l'élément est une création : un retrait n'y désigne rien.
        def destroy_existing
          errors.add(:_destroy, :requires_existing) if _destroy == true
        end

        # Absente, la liste est refusée (`missing`) : la croire vide donnerait tous les flux à un
        # administrateur local. À `null`, ce n'est pas une liste (`not_a_list`).
        def data_stream_codes_required
          errors.add(:data_stream_codes, :missing) unless data_stream_codes_given?
        end
      end
    end
  end
end
