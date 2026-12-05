# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Memberships::Create do
  include ActiveJob::TestHelper

  describe ".call" do
    # Le décor : un administrateur local habilité sur CERTDC ajoute un agent à son organisation, abonnée à
    # CERTDC et AEC. Seul un administrateur local ajoute : la policy écarte le membre avant l'organizer.
    let(:organization_link) { create(:organization_link, siret: "21750056000016", insee_code: "75056") }
    let(:actor) do
      create(:agent, email: "admin@ville.fr").tap do
        create(:membership, :local_administrator, agent: it, organization_link:, data_stream_codes: ["CERTDC"])
      end
    end

    def subscriptions
      build(:portail_subscription_list, subscriptions: [
        build(:portail_subscription, data_stream_code: "CERTDC"),
        build(:portail_subscription, id: "sub-2", data_stream_code: "AEC")
      ])
    end

    # Le rattachement tel que le contrôleur le construit, depuis l'organisation de l'administrateur.
    def addition(email: "alice.martin@ville.fr", role: "member", data_stream_codes: ["CERTDC"])
      organization_link.memberships.build(email:, role:, data_stream_codes:)
    end

    def add(membership) = described_class.call(membership:, subscriptions:, actor:, request_id: "req-1")

    def origin = {request_id: "req-1", actor_agent_id: actor.id, actor_email: "admin@ville.fr"}

    def expect_organization_named(name)
      expect(Hubee::HubAPI::Organizations).to receive(:find).with(siret: "21750056000016", insee_code: "75056")
        .and_return(Hubee::Organization.new(name:))
    end

    def written = [Agent.count, OrganizationLink.count, Membership.count, DataStreamAccess.count, Event.count]

    it "adds a new agent, traces the administrator who added him and invites him" do
      expect_organization_named("Mairie de Paris")
      added = addition(data_stream_codes: ["CERTDC", "AEC"])

      result = add(added)

      expect(result).to be_success
      expect(result.membership).to have_attributes(persisted?: true, role: "member", organization_link:)
      expect(result.membership.reload.data_stream_codes).to contain_exactly("CERTDC", "AEC")
      expect(result.membership.agent).to have_attributes(email: "alice.martin@ville.fr", first_name: nil, provider_sub: nil)
      granted = {
        "request_id" => "req-1", "actor_agent_id" => actor.id, "actor_email" => "admin@ville.fr",
        "email" => "alice.martin@ville.fr", "siret" => "21750056000016", "insee_code" => "75056",
        "role" => "member", "data_stream_codes" => ["CERTDC", "AEC"]
      }
      expect(Event.order(:created_at).pluck(:event_type, :metadata)).to eq([
        ["agent.created", granted.merge("send_invitation" => true)],
        ["membership.created", granted]
      ])
      expect(Hubee::InviteAgentJob).to have_been_enqueued.exactly(:once)
        .with(result.membership, organization_name: "Mairie de Paris", origin:)
    end

    it "attaches an agent of another organisation, his identity and other membership untouched, and invites him" do
      expect_organization_named("Mairie de Paris")
      known = create(:agent, email: "alice.martin@ville.fr", first_name: "Alice", last_name: "Dupont")
      elsewhere = create(:membership, agent: known, data_stream_codes: ["AEC"])

      result = add(addition(email: "Alice.Martin@ville.fr"))

      expect(result).to be_success
      expect(result.membership).to have_attributes(agent: known, organization_link:)
      expect(known.reload).to have_attributes(first_name: "Alice", last_name: "Dupont")
      expect(known.memberships).to contain_exactly(elsewhere, result.membership)
      expect(elsewhere.reload.data_stream_codes).to eq(["AEC"])
      expect(Event.pluck(:event_type)).to eq(["membership.created"])
      expect(Hubee::InviteAgentJob).to have_been_enqueued.exactly(:once)
        .with(result.membership, organization_name: "Mairie de Paris", origin:)
    end

    it "refuses an agent already attached to the organisation, writing nothing and inviting no one" do
      known = create(:agent, email: "alice.martin@ville.fr")
      create(:membership, agent: known, organization_link:, data_stream_codes: ["CERTDC"])
      actor
      refused = addition

      result = nil
      expect { result = add(refused) }.not_to change { written }

      expect(result).to be_failure
      expect(refused.errors.details).to eq(agent_id: [{error: :taken, value: known.id}])
      expect(Hubee::InviteAgentJob).not_to have_been_enqueued
    end

    it "refuses an agent attached under the same SIRET with another insee code, writing nothing and inviting no one" do
      known = create(:agent, email: "alice.martin@ville.fr")
      same_siret = create(:organization_link, siret: "21750056000016", insee_code: "75101")
      create(:membership, agent: known, organization_link: same_siret, data_stream_codes: ["CERTDC"])
      actor
      refused = addition

      result = nil
      expect { result = add(refused) }.not_to change { written }

      expect(result).to be_failure
      expect(refused.errors.details).to eq(organization_link: [{error: :siret_already_attached}])
      expect(Hubee::InviteAgentJob).not_to have_been_enqueued
    end

    it "reports every error together, writing nothing" do
      actor
      refused = addition(email: "alice", data_stream_codes: [])

      result = nil
      expect { result = add(refused) }.not_to change { written }

      expect(result).to be_failure
      expect(refused.errors.details).to eq(
        email: [{error: :invalid, value: "alice"}], data_stream_codes: [{error: :required_for_member}]
      )
      expect(Hubee::InviteAgentJob).not_to have_been_enqueued
    end

    it "refuses a code outside the subscriptions, whatever the browser posted" do
      actor
      refused = addition(data_stream_codes: ["CERTDC", "RECENSEMENT"])

      result = nil
      expect { result = add(refused) }.not_to change { written }

      expect(result).to be_failure
      expect(refused.errors.details).to eq(data_stream_codes: [{error: :not_subscribed, code: "RECENSEMENT"}])
      expect(Hubee::InviteAgentJob).not_to have_been_enqueued
    end

    # Il verra tous les flux, y compris ceux de futurs abonnements.
    it "admits a local administrator without habilitation" do
      expect_organization_named("Mairie de Paris")

      result = add(addition(role: "local_administrator", data_stream_codes: []))

      expect(result).to be_success
      expect(result.membership).to have_attributes(persisted?: true, role: "local_administrator", data_stream_codes: [])
    end

    it "invites with the SIRET alone when the referential cannot name the organisation" do
      expect(Hubee::HubAPI::Organizations).to receive(:find).and_raise(Hubee::HubAPI::NotFound)

      result = add(addition)

      expect(result).to be_success
      expect(Hubee::InviteAgentJob).to have_been_enqueued.exactly(:once)
        .with(result.membership, organization_name: nil, origin:)
    end

    it "invites with the SIRET alone when the referential is unavailable" do
      expect(Hubee::HubAPI::Organizations).to receive(:find).and_raise(Hubee::HubAPI::Unavailable)

      result = add(addition)

      expect(result).to be_success
      expect(Hubee::InviteAgentJob).to have_been_enqueued.exactly(:once)
        .with(result.membership, organization_name: nil, origin:)
    end

    it "succeeds and reports when the queue refuses the invitation" do
      expect_organization_named("Mairie de Paris")
      expect(Hubee::InviteAgentJob.queue_adapter).to receive(:enqueue).and_raise(ActiveJob::EnqueueError, "queue down")
      expect(Rails.error).to receive(:report)
        .with(an_instance_of(ActiveJob::EnqueueError), handled: true, context: {membership_id: an_instance_of(String)})

      result = add(addition)

      expect(result).to be_success
      expect(result.membership).to be_persisted
      expect(Hubee::InviteAgentJob).not_to have_been_enqueued
    end
  end
end
