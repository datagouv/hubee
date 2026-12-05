# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        module Shared
          # Chaque organisation à rattacher doit exister au référentiel V1. Le form donne les rattachements à créer
          # (`new_memberships`) dont le SIRET et le code INSEE sont valides. Un refus nomme le rattachement qu'il
          # vise (`on:`) ; le contrôleur range son motif.
          class CheckOrganizations
            include Interactor

            def call
              context.form.new_memberships.each { ask_referential(it) }
              # Organisations et abonnements viennent de deux familles d'erreurs : ici celle des organisations,
              # Hubee::HubAPI ; celle des abonnements est API::HubAPI.
            rescue Hubee::HubAPI::Unavailable => e
              # Une indisponibilité n'est pas un motif : elle ne masque pas ceux déjà établis.
              Rails.logger.error("Référentiel des organisations indisponible — #{e.message}")
              context.unavailable = true
            end

            private

            # Toujours le référentiel, même pour une organisation connue de la V2 : une organisation
            # supprimée en V1 n'y est jamais effacée.
            def ask_referential(membership)
              membership.organization_name =
                Hubee::HubAPI::Organizations.find(siret: membership.siret, insee_code: membership.insee_code).name
            rescue Hubee::HubAPI::NotFound
              (context.refusals ||= []) << [:unknown_organization, {on: membership}]
            end
          end
        end
      end
    end
  end
end
