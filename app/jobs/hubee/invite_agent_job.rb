# frozen_string_literal: true

module Hubee
  # Une invitation par rattachement : l'agent est invité de nouveau quand une autre organisation l'ajoute,
  # ou la même après un retrait. `origin` est l'origine de la trace (Hash à clés symboles), posée par
  # l'appelant.
  class InviteAgentJob < ApplicationJob
    discard_on ActiveJob::DeserializationError
    # Un 4xx SMTP : le serveur a refusé le message, rien n'est parti.
    retry_on Net::SMTPServerBusy, wait: :polynomially_longer, attempts: 5

    def perform(membership, organization_name:, origin:)
      # Rejoué après une remise réussie (à la main, ou par un worker relancé) : pas de second courriel.
      return if already_invited?(membership)

      agent = membership.agent
      organization_link = membership.organization_link
      AgentMailer.invitation(agent, organization_name:, siret: organization_link.siret).deliver_now
      Event.create!(eventable: agent, event_type: "agent.invited", metadata: metadata(membership, origin))
    end

    private

    # Ni nom ni téléphone : l'adresse suffit à désigner l'agent, même après sa suppression.
    def metadata(membership, origin)
      organization_link = membership.organization_link
      origin.merge(
        email: membership.agent.email, siret: organization_link.siret,
        insee_code: organization_link.insee_code, membership_id: membership.id
      )
    end

    def already_invited?(membership)
      Event.where(eventable: membership.agent, event_type: "agent.invited")
        .where("metadata->>'membership_id' = ?", membership.id.to_s)
        .exists?
    end
  end
end
