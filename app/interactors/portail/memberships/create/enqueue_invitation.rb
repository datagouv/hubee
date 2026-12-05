# frozen_string_literal: true

module Portail
  module Memberships
    class Create
      # Le portail invite toujours : chaque ajout crée un rattachement, et le job n'invite qu'une fois par
      # rattachement.
      class EnqueueInvitation
        include Interactor

        # Active Job ne rattrape que son erreur de mise en file : `perform_later` rend alors `false` et garde
        # l'erreur sur le job. Solid Queue, lui, lève la sienne, qui n'en est pas une sous-classe, et
        # l'adaptateur de demain la sienne encore : toute erreur de cet appel, et de lui seul, dit la même
        # chose. L'agent est ajouté et l'invitation peut être renvoyée : le refus est signalé sans changer
        # le résultat.
        def call
          Hubee::InviteAgentJob.perform_later(
            context.membership, organization_name: context.organization_name, origin: context.origin
          ) do |job|
            report_refusal(job.enqueue_error) unless job.successfully_enqueued?
          end
        rescue => e
          report_refusal(e)
        end

        private

        # L'identifiant seul : l'origine porte l'adresse de l'administrateur, à ne pas diffuser.
        def report_refusal(error)
          Rails.error.report(error, handled: true, context: {membership_id: context.membership.id})
        end
      end
    end
  end
end
