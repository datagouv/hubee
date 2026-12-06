# frozen_string_literal: true

# Le décor des specs de la modification d'un agent : le cas standard, un membre habilité sur un flux.
module AgentUpdateHelpers
  def habilitated_agent(email: "alice.martin@ville.fr", civility: nil, siret: "21750056000016", insee_code: "75056")
    agent = create(:agent, email:, civility:)
    attach_agent(agent, siret:, insee_code:)
    agent.reload
  end

  def attach_agent(agent, siret:, insee_code:, role: "member", codes: ["CERTDC"])
    link = OrganizationLink.find_or_create_by!(siret:, insee_code:)
    create(:membership, agent:, organization_link: link, role:, data_stream_codes: codes)
  end

  # L'agent comme le contrôleur le charge, rattachements préchargés : sur l'objet même, que la spec examine.
  # Des rattachements déjà lus par la spec restent ceux qu'elle examine.
  def agent_update_form(agent, payload)
    unless agent.association(:memberships).loaded?
      ActiveRecord::Associations::Preloader.new(records: [agent], associations: {memberships: %i[organization_link data_stream_accesses]}).call
    end
    API::Internal::V1::AgentUpdateForm.new(agent:, payload:)
  end
end

RSpec.configure { it.include AgentUpdateHelpers }
