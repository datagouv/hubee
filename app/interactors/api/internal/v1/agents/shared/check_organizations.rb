# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        module Shared
          # Chaque organisation à rattacher doit exister au référentiel V1. Le form désigne les entrées à
          # vérifier (`organization_entries`) : celles dont le SIRET et le code INSEE sont valides. Un refus
          # nomme l'entrée qu'il vise (`on:`) ; le contrôleur range son motif.
          class CheckOrganizations
            include Interactor

            def call
              context.form.organization_entries.each { ask_referential(it) }
              # Organisations et flux viennent de deux familles d'erreurs : ici celle des organisations, Hubee::HubAPI.
            rescue Hubee::HubAPI::Unavailable => e
              # Une indisponibilité n'est pas un motif : elle ne masque pas ceux déjà établis.
              Rails.logger.error("Référentiel des organisations indisponible — #{e.message}")
              context.unavailable = true
            end

            private

            # Toujours le référentiel, même pour une organisation connue de la V2 : une organisation
            # supprimée en V1 n'y est jamais effacée.
            def ask_referential(entry)
              entry.organization_name = Hubee::HubAPI::Organizations.find(siret: entry.siret, insee_code: entry.insee_code).name
            rescue Hubee::HubAPI::NotFound
              (context.refusals ||= []) << [:unknown_organization, {on: entry}]
            end
          end
        end
      end
    end
  end
end
