# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        class Update
          include Interactor::Organizer

          # Les vérifications accumulent leurs motifs sans s'interrompre. Seule Save écrit, après les appels
          # réseau : la transaction ne reste jamais ouverte pendant l'un d'eux.
          organize Shared::ValidatePayload, CheckEmailAvailability, EnsureOrganizationsExist, Shared::CheckDataStreams,
            Shared::EnsureNoRefusal, Save
        end
      end
    end
  end
end
