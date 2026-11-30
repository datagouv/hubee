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
    membership = create(:membership, agent:, organization_link: link, role:)
    codes.each { membership.data_stream_accesses.create!(data_stream_code: it) }
    membership
  end

  def agent_update_form(agent, payload)
    API::Internal::V1::AgentUpdateForm.new(agent:, memberships: agent.memberships.to_a, payload:)
  end
end

RSpec.configure { it.include AgentUpdateHelpers }
