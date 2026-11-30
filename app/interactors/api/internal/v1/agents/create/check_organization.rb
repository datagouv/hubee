# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        class Create
          # Même appel qu'Update::EnsureOrganizationsExist, mais pas la même intention, donc pas d'étape
          # partagée : celle-ci résout l'organisation, dont le nom sert à l'invitation ; celle-là vérifie
          # seulement que chaque organisation créée existe, et jette la réponse.
          class CheckOrganization
            include Interactor

            def call
              return unless form.valid_on?(:siret, :insee_code)

              ask_referential
            end

            private

            def form = context.form

            # Toujours le référentiel, même pour une organisation connue de la V2 : une organisation
            # supprimée en V1 n'y est jamais effacée.
            # Une indisponibilité n'est pas un motif : elle ne masque pas ceux déjà établis.
            def ask_referential
              context.organization_name = HubAPI::Organizations.find(siret: form.siret, insee_code: form.insee_code).name
            rescue HubAPI::NotFound
              (context.refusals ||= []) << :unknown_organization
            rescue HubAPI::Unavailable => e
              Rails.logger.error("Référentiel des organisations indisponible — #{e.message}")
              context.unavailable = true
            end
          end
        end
      end
    end
  end
end
