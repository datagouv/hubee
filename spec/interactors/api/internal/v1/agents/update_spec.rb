# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::Agents::Update do
  let(:api_client) { create(:oauth_application, name: "admin-portal") }

  describe ".call" do
    def update(form) = described_class.call(form:, api_client:, request_id: "req-1", declared_actor: "admin:42")

    def creation(siret: "21130055300016", insee_code: "13055", codes: ["CERTDC"])
      {"siret" => siret, "insee_code" => insee_code, "role" => "member", "data_stream_codes" => codes}
    end

    it "adds a membership once the referential knows its organisation, subscribed to its codes" do
      agent = habilitated_agent
      stub_hub_api_organization_found(siret: "21130055300016", type: "SI", branch_code: "13055")
      stub_subscribed_data_streams("DECES", siret: "21130055300016", insee_code: "13055")

      result = update(agent_update_form(agent, {"memberships" => [creation(codes: ["DECES"])]}))

      expect(result).to be_success
      expect(result.agent.memberships.map { [it.organization_link.siret, it.data_stream_codes] })
        .to contain_exactly(["21750056000016", ["CERTDC"]], ["21130055300016", ["DECES"]])
      expect(Event.sole.event_type).to eq("membership.created")
    end

    # L'abonnement au flux déjà détenu a pris fin : seul le code ajouté est jugé.
    it "judges against the subscriptions only the codes a modification adds" do
      agent = habilitated_agent
      stub_subscribed_data_streams("DECES")

      result = update(agent_update_form(agent, {"memberships" => [
        {"id" => agent.memberships.sole.id, "data_stream_codes" => ["CERTDC", "DECES"]}
      ]}))

      expect(result).to be_success
      expect(agent.memberships.reload.sole.data_stream_codes).to contain_exactly("CERTDC", "DECES")
    end

    it "gathers every reason of a refused request and writes nothing" do
      agent = habilitated_agent
      stub_hub_api_organization_not_found(siret: "21130055300016")
      stub_subscribed_data_streams("CERTDC")
      form = agent_update_form(agent, {"email" => "alice", "memberships" => [
        {"id" => agent.memberships.sole.id, "data_stream_codes" => ["CERTDC", "DECES"]}, creation
      ]})

      result = nil
      expect { result = update(form) }.not_to change { [Membership.count, Event.count] }

      expect(result).to be_failure
      expect(result.form.agent.errors.details[:email]).to eq([{error: :invalid, value: "alice"}])
      update_entry, creation_entry = result.form.requested_membership_at(0), result.form.requested_membership_at(1)
      expect(result.refusals).to eq([
        [:unknown_organization, {on: creation_entry}], [:not_subscribed, {code: "DECES", on: update_entry}]
      ])
      expect([update_entry, creation_entry].map { it.errors.to_hash }).to eq([{}, {}])
    end

    it "refuses an address another agent carries" do
      create(:agent, email: "bob.durand@ville.fr")

      result = update(agent_update_form(habilitated_agent, {"email" => "bob.durand@ville.fr"}))

      expect(result).to be_failure
      expect(result.refusals).to eq([:email_taken])
      expect(Agent.where(email: "bob.durand@ville.fr").count).to eq(1)
    end

    it "writes nothing while the referential does not answer" do
      stub_hub_api_organization_error(siret: "21130055300016")
      expect(Rails.logger).to receive(:error).with(/\ARéférentiel des organisations indisponible — /)
      form = agent_update_form(habilitated_agent, {"memberships" => [creation]})

      result = nil
      expect { result = update(form) }.not_to change { Membership.count }

      expect(result).to be_failure
      expect(result.unavailable).to be(true)
    end
  end
end
