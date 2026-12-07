# frozen_string_literal: true

module API
  module Internal
    module V1
      # Un élément de `memberships` d'une modification d'agent, à sa position dans la requête : ses motifs, et
      # le rattachement qu'il crée, modifie ou retire quand le form l'a affecté à l'agent. Les étapes partagées
      # avec l'enregistrement (Shared::CheckOrganizations, Shared::CheckSubscriptions) le lisent comme le form
      # de l'enregistrement, et y rangent leurs refus.
      class RequestedMembership
        include ActiveModel::Validations

        attr_reader :position, :element, :membership, :data_stream_codes_before
        # Le nom que le référentiel donne à l'organisation, posé par Shared::CheckOrganizations.
        attr_accessor :organization_name

        def initialize(position:, element:)
          @position = position
          @element = element
        end

        # Les codes d'avant la demande se lisent quand le form désigne le rattachement, avant de lui affecter
        # la demande. Un rattachement à créer n'en a pas.
        def membership=(membership)
          @membership = membership
          @data_stream_codes_before = membership.new_record? ? [] : membership.data_stream_codes
        end

        def siret = membership.organization_link.siret

        def insee_code = membership.organization_link.insee_code

        def valid_on?(*attributes) = attributes.none? { errors.include?(it) }

        # Seuls les codes que l'élément ajoute : ceux déjà détenus ont été vérifiés à leur attribution, et un
        # abonnement qui a pris fin ne doit pas bloquer la correction d'un autre champ.
        def data_stream_codes_to_verify = membership.data_stream_codes - data_stream_codes_before

        def removal? = membership.marked_for_destruction?

        # La valeur reçue, que les messages citent.
        def read_attribute_for_validation(attribute) = element.is_a?(Hash) ? element[attribute.to_s] : nil
      end
    end
  end
end
