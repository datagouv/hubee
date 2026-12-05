# frozen_string_literal: true

module Portail
  module Memberships
    class Create
      # Le portail invite toujours : chaque ajout crée un rattachement, et le job n'invite qu'une fois par
      # rattachement.
      class EnqueueInvitation
        include Interactor

        # Une file qui refuse le job ne lève pas : `perform_later` garde l'erreur sur le job. L'agent est
        # ajouté et l'invitation peut être renvoyée : le refus est signalé sans changer le résultat.
        def call
          Hubee::InviteAgentJob.perform_later(
            context.membership, organization_name: context.organization_name, origin: context.origin
          ) do |job|
            report_refusal(job) unless job.successfully_enqueued?
          end
        end

        private

        # L'identifiant seul : l'origine porte l'adresse de l'administrateur, à ne pas diffuser.
        def report_refusal(job)
          Rails.error.report(job.enqueue_error, handled: true, context: {membership_id: context.membership.id})
        end
      end
    end
  end
end
