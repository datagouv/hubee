# frozen_string_literal: true

module API
  module Internal
    module V1
      module Agents
        class Create
          # Un agent invité est un agent créé par un appel qui l'a demandé : ni un rejeu, ni un agent
          # déjà connu rattaché à une autre organisation.
          class EnqueueInvitation
            include Interactor

            def call
              return unless context.agent_created && form.send_invitation

              enqueue
            end

            private

            def form = context.form

            # L'agent est enregistré : une file indisponible ne doit pas changer la réponse.
            def enqueue
              Hubee::InviteAgentJob.perform_later(
                context.membership, organization_name: form.organization_name, origin: context.origin
              )
            rescue => e
              Rails.error.report(e, handled: true)
            end
          end
        end
      end
    end
  end
end
