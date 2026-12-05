# frozen_string_literal: true

# Un agent connecté par ProConnect, rattaché à l'organisation simulée avec son rôle et ses
# habilitations.
module PortailSignInHelper
  # Le cas standard du portail : un membre habilité sur le flux des télédossiers servis. Un membre a
  # toujours au moins une habilitation (Membership#member_habilitated) : la factory refuse une liste vide.
  def sign_in_member(data_stream_codes: ["CERTDC"])
    agent = create(:agent, provider_sub: "sub-membre")
    create(:membership, agent:, organization_link: proconnect_organization_link, data_stream_codes:)
    sign_in_via_proconnect(agent: agent)
    agent
  end

  def sign_in_local_administrator(data_stream_codes: [])
    agent = create(:agent, provider_sub: "sub-membre")
    create(:membership, :local_administrator, agent:, organization_link: proconnect_organization_link, data_stream_codes:)
    sign_in_via_proconnect(agent: agent)
    agent
  end
end

RSpec.configure do |config|
  config.include PortailSignInHelper, type: :request
end
