# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Memberships::Update do
  describe ".traced_state" do
    it "reads the traced fields of a membership, the data streams sorted" do
      membership = create(:membership, job_title: "Juriste", phone_number: "01 42 76 20 00", data_stream_codes: ["CERTDC", "AEC"])

      expect(described_class.traced_state(membership)).to eq("role" => "member", "job_title" => "Juriste",
        "phone_number" => "+33142762000", "mobile_phone_number" => nil, "active" => true, "data_stream_codes" => ["AEC", "CERTDC"])
    end
  end

  describe ".call" do
    # Le décor : un administrateur local habilité sur CERTDC modifie un membre de son organisation, abonnée à
    # CERTDC et AEC. La policy a écarté le membre, et les champs d'accès de son propre rattachement, avant
    # l'organizer.
    let(:organization_link) { create(:organization_link, siret: "21750056000016", insee_code: "75056") }
    let!(:actor) do
      create(:agent, email: "admin@ville.fr").tap do
        create(:membership, :local_administrator, agent: it, organization_link:, data_stream_codes: ["CERTDC"])
      end
    end
    let!(:membership) do
      create(:membership, agent: create(:agent, email: "alice.martin@ville.fr"), organization_link:,
        data_stream_codes: ["CERTDC"])
    end

    def subscriptions
      build(:portail_subscription_list, subscriptions: [
        build(:portail_subscription, data_stream_code: "CERTDC"),
        build(:portail_subscription, id: "sub-2", data_stream_code: "AEC")
      ])
    end

    def update(attributes: {}, data_stream_codes: nil, data_stream_scope: nil)
      described_class.call(membership:, attributes:, data_stream_codes:, data_stream_scope:, subscriptions:,
        actor:, request_id: "req-1")
    end

    def written = [Membership.count, DataStreamAccess.count, Event.count]

    it "updates the agent and traces the administrator who did it" do
      result = update(attributes: {job_title: "Juriste", role: "local_administrator"}, data_stream_codes: ["AEC"],
        data_stream_scope: "some")

      expect(result).to be_success
      expect(membership.reload).to have_attributes(job_title: "Juriste", role: "local_administrator", data_stream_codes: ["AEC"])
      expect(Event.sole).to have_attributes(event_type: "membership.updated", eventable: membership, metadata: {
        "request_id" => "req-1", "actor_agent_id" => actor.id, "actor_email" => "admin@ville.fr",
        "email" => "alice.martin@ville.fr", "siret" => "21750056000016", "insee_code" => "75056",
        "before" => {"job_title" => nil, "role" => "member", "data_stream_codes" => ["CERTDC"]},
        "after" => {"job_title" => "Juriste", "role" => "local_administrator", "data_stream_codes" => ["AEC"]}
      })
    end

    it "writes nothing when the input is invalid" do
      expect { update(attributes: {phone_number: "12 34"}, data_stream_codes: ["AEC"]) }.not_to change { written }

      expect(membership.errors.details).to eq(phone_number: [{error: :invalid, value: "1234"}])
    end

    it "leaves the other memberships of the agent untouched" do
      elsewhere = create(:membership, agent: membership.agent, job_title: "Ailleurs", data_stream_codes: ["AEC"])

      update(attributes: {job_title: "Juriste", active: "false"}, data_stream_codes: ["AEC"])

      expect(elsewhere.reload).to have_attributes(job_title: "Ailleurs", active: true, role: "member", data_stream_codes: ["AEC"])
    end
  end
end
