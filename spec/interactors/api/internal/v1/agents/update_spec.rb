# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::Agents::Update do
  let(:api_client) { build_stubbed(:oauth_application, name: "systeme-interne") }
  let!(:agent) { create(:agent, email: "alice.martin@ville.fr") }
  # Le cas standard : un membre habilité sur un flux.
  let!(:membership) do
    create(:membership, agent:, organization_link: create(:organization_link, siret: "21750056000016", insee_code: "75056")).tap do
      create(:data_stream_access, membership: it, data_stream_code: "CERTDC")
    end
  end

  describe ".call" do
    # Comme le controller : l'agent chargé avec ses rattachements, leur organisation et leurs flux.
    def update(**attributes)
      loaded = Agent.includes(memberships: %i[organization_link data_stream_accesses]).find(agent.id)
      form = API::Internal::V1::AgentUpdateForm.new(agent: loaded, **attributes)
      described_class.call(form:, api_client:, request_id: "req-1")
    end

    def creation(overrides = {})
      {"siret" => "21690123400019", "insee_code" => "69123", "role" => "member", "data_stream_codes" => ["DECES"]}.merge(overrides)
    end

    it "corrects the agent" do
      result = update(email: "alice.dupont@ville.fr", civility: "ms")

      expect(result).to be_success
      expect(agent.reload).to have_attributes(email: "alice.dupont@ville.fr", civility: "ms")
    end

    it "checks the network, then writes the identity and the memberships" do
      stub_hub_api_organization_found(siret: "21690123400019", type: "SI", branch_code: "69123")
      stub_hub_api_v2_data_stream(code: "DECES")
      stub_hub_api_v2_data_stream(code: "AEC")

      result = update(email: "alice.dupont@ville.fr", memberships: [
        {"id" => membership.id, "data_stream_codes" => ["CERTDC", "AEC"]},
        creation
      ])

      expect(result).to be_success
      expect(agent.reload.email).to eq("alice.dupont@ville.fr")
      expect(membership.data_stream_accesses.pluck(:data_stream_code)).to contain_exactly("CERTDC", "AEC")
      expect(agent.memberships.count).to eq(2)
      expect(Event.pluck(:event_type)).to contain_exactly("agent.updated", "membership.updated", "membership.created")
    end

    it "writes nothing when the payload is invalid" do
      result = update(email: "pas-une-adresse")

      expect(result).to be_failure
      expect(agent.reload.email).to eq("alice.martin@ville.fr")
      expect(Event.count).to eq(0)
    end

    # Le motif n'est rangé que sur l'élément : le form le rend, ce qui arrête la demande.
    it "stops on a reason carried by an element only, writing nothing" do
      stub_hub_api_organization_found(siret: "21690123400019", type: "SI", branch_code: "69123")
      stub_hub_api_v2_data_stream(code: "DECES")

      result = update(email: "alice.dupont@ville.fr", memberships: [creation("role" => "x")])

      expect(result).to be_failure
      expect(result.form.error_details).to eq(memberships: {"0" => {role: ["n'est pas inclus(e) dans la liste"]}})
      expect(agent.reload.email).to eq("alice.martin@ville.fr")
      expect(Event.count).to eq(0)
    end

    it "refuses an address carried by another agent without writing" do
      create(:agent, email: "alice.dupont@ville.fr")

      result = update(email: "alice.dupont@ville.fr")

      expect(result).to be_failure
      expect(result.refusals).to eq([:email_taken])
      expect(agent.reload.email).to eq("alice.martin@ville.fr")
      expect(Event.count).to eq(0)
    end

    it "gathers the refusals of the network checks, writing nothing" do
      stub_hub_api_organization_not_found(siret: "21690123400019")
      stub_hub_api_v2_data_stream_not_found(code: "INCONNU")

      result = update(email: "alice.dupont@ville.fr", memberships: [
        {"id" => membership.id, "data_stream_codes" => ["CERTDC", "INCONNU"]},
        creation("data_stream_codes" => ["INCONNU"])
      ])

      expect(result).to be_failure
      expect(result.refusals).to eq([
        [:unknown_organization, {membership: 1}],
        [:unknown_data_stream, {code: "INCONNU", membership: 0}],
        [:unknown_data_stream, {code: "INCONNU", membership: 1}]
      ])
      expect(agent.reload.email).to eq("alice.martin@ville.fr")
      expect(agent.memberships.count).to eq(1)
      expect(Event.count).to eq(0)
    end

    it "writes nothing when a referential cannot answer" do
      stub_hub_api_organization_error(siret: "21690123400019")
      stub_hub_api_v2_data_stream(code: "DECES")

      result = update(memberships: [creation])

      expect(result).to be_failure
      expect(result.unavailable).to be(true)
      expect(agent.memberships.count).to eq(1)
      expect(Event.count).to eq(0)
    end
  end
end
