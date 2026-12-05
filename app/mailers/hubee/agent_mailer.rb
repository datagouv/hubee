# frozen_string_literal: true

module Hubee
  class AgentMailer < ApplicationMailer
    def invitation(agent, organization_name:, siret:)
      @agent = agent
      # Nul tant que l'agent n'a pas ouvert sa première session : le courriel le salue alors sans nom.
      @agent_name = [agent.first_name, agent.last_name].compact_blank.join(" ").presence
      @organization_name = organization_name.presence
      @siret = siret

      mail(to: agent.email)
    end
  end
end
