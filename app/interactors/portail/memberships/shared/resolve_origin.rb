# frozen_string_literal: true

module Portail
  module Memberships
    module Shared
      # L'origine que l'écriture et l'invitation mettent en tête de leurs traces : l'administrateur qui ajoute
      # ou modifie, désigné aussi par son adresse pour rester lisible après sa suppression.
      class ResolveOrigin
        include Interactor

        def call
          actor = context.actor
          context.origin = {request_id: context.request_id, actor_agent_id: actor.id, actor_email: actor.email}
        end
      end
    end
  end
end
