# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        # L'origine d'une trace, en tête de ses métadonnées (cf. docs/DATABASE.md) : le client, la requête
        # et, quand le client la déclare, la personne. Sans déclaration, la clé est absente : une trace ne
        # prétend pas que personne n'a agi.
        module TraceOrigin
          private

          def trace_origin
            {api_client: context.api_client.name, api_client_uid: context.api_client.uid, request_id: context.request_id}
              .merge({declared_actor: context.declared_actor}.compact)
          end
        end
      end
    end
  end
end
