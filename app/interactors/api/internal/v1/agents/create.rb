# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        class Create
          include Interactor::Organizer

          # Les vérifications accumulent leurs motifs sans s'interrompre. Seule Register écrit dans une
          # transaction, après les appels réseau : elle ne reste jamais ouverte pendant l'un d'eux.
          organize ValidatePayload, CheckMemberships, Shared::CheckOrganizations, Shared::CheckSubscriptions, EnsureNoRefusal,
            ResolveOrigin, BuildMembership, Register, EnqueueInvitation
        end
      end
    end
  end
end
