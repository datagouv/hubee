# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        class Update
          # Même appel que Create::CheckOrganization, mais pas la même intention, donc pas d'étape partagée :
          # celle-là résout l'organisation, dont le nom sert à l'invitation ; celle-ci vérifie seulement que
          # chaque organisation créée existe, et jette la réponse.
          class EnsureOrganizationsExist
            include Interactor

            def call
              ask_referential(form.organizations_to_verify)
            end

            private

            def form = context.form

            # Toujours le référentiel, même pour une organisation connue de la V2 : une organisation
            # supprimée en V1 n'y est jamais effacée. Le form a déjà écarté les doublons : une demande par
            # entrée. Une indisponibilité n'est pas un motif : elle ne masque pas ceux déjà établis, et
            # arrête la vérification.
            def ask_referential(entries)
              entries.each do |entry|
                HubAPI::Organizations.find(**entry.slice(:siret, :insee_code))
              rescue HubAPI::NotFound
                (context.refusals ||= []) << [:unknown_organization, {membership: entry[:membership]}]
              end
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
