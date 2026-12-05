# frozen_string_literal: true

module Portail
  module Memberships
    class Create
      # Le nom n'orne que le courriel d'invitation : sans lui, l'agent est invité par le SIRET seul.
      # Une panne du référentiel est déjà signalée par sa frontière.
      class ResolveOrganizationName
        include Interactor

        def call
          organization_link = context.membership.organization_link
          context.organization_name = Hubee::HubAPI::Organizations.find(
            siret: organization_link.siret, insee_code: organization_link.insee_code
          ).name
        rescue Hubee::HubAPI::NotFound, Hubee::HubAPI::Unavailable
          context.organization_name = nil
        end
      end
    end
  end
end
