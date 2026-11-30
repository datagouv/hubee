# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        # Les morceaux des traces de l'espace interne, que chaque trace assemble en commençant par
        # `**actor_metadata` :
        # - actor_metadata : l'origine de l'écriture (le client, la requête, la personne déclarée) ;
        # - membership_reference : la désignation d'un rattachement (l'adresse, le SIRET, le code INSEE),
        #   qui se lit encore une fois l'agent ou le rattachement supprimé ;
        # - membership_snapshot : l'état d'un rattachement qui va disparaître.
        # Aucun refus ici : l'étape qui l'inclut garde les siens.
        module TraceMetadata
          extend ActiveSupport::Concern

          private

          # Le client, la requête, qui relie la trace au journal du client, et la personne que le client
          # déclare. Sans déclaration, la clé est absente : une trace ne prétend pas que personne n'a agi.
          def actor_metadata
            {
              api_client: context.api_client.name,
              api_client_uid: context.api_client.uid,
              request_id: context.request_id
            }.merge({declared_actor: context.declared_actor}.compact)
          end

          def membership_reference(membership)
            {
              email: membership.agent.email,
              siret: membership.organization_link.siret,
              insee_code: membership.organization_link.insee_code
            }
          end

          # L'état d'un rattachement qui va disparaître. Codes triés : la trace se relit et se compare sans
          # dépendre de l'ordre de lecture.
          def membership_snapshot(membership)
            {
              siret: membership.organization_link.siret,
              insee_code: membership.organization_link.insee_code,
              role: membership.role,
              data_stream_codes: membership.data_stream_codes.sort
            }
          end
        end
      end
    end
  end
end
