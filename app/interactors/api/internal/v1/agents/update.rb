# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        class Update
          include Interactor::Organizer

          # Les vérifications accumulent leurs motifs sans s'interrompre. Seule Write écrit, après les
          # appels réseau : la transaction ne reste jamais ouverte pendant l'un d'eux.
          organize ValidatePayload, CheckEmailAvailability, Shared::CheckOrganizations, Shared::CheckSubscriptions,
            EnsureNoRefusal, Write
        end
      end
    end
  end
end
