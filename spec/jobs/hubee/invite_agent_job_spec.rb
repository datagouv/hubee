# frozen_string_literal: true

require "rails_helper"

RSpec.describe Hubee::InviteAgentJob do
  include ActiveJob::TestHelper

  let(:agent) { create(:agent, email: "alice.martin@ville.fr") }
  let(:organization_link) { create(:organization_link, siret: "21750056000016", insee_code: "75056") }
  let(:membership) { create(:membership, agent:, organization_link:) }

  let(:origin) { {api_client: "systeme-interne", api_client_uid: "uid-123", request_id: "req-42"} }

  describe "on a temporary refusal of the mail server" do
    it "retries the delivery later" do
      delivery = instance_double(ActionMailer::MessageDelivery)
      expect(Hubee::AgentMailer).to receive(:invitation).and_return(delivery)
      expect(delivery).to receive(:deliver_now).and_raise(Net::SMTPServerBusy.new("451 try again later"))

      expect { described_class.perform_now(membership, organization_name: nil, origin:) }
        .to change { enqueued_jobs.size }.by(1)
    end
  end

  describe "#perform" do
    it "delivers the invitation to the agent, naming the organisation" do
      described_class.perform_now(membership, organization_name: "Mairie de Paris", origin:)

      expect(ActionMailer::Base.deliveries.size).to eq(1)
      mail = ActionMailer::Base.deliveries.last
      expect(mail.to).to eq(["alice.martin@ville.fr"])
      expect(mail.subject).to eq("[HubEE] Votre accès au portail HubEE")
      expect(mail.text_part.body.decoded).to include("l'organisation Mairie de Paris (SIRET 21750056000016)")
    end

    it "delivers it without a name when the referential had none" do
      described_class.perform_now(membership, organization_name: nil, origin:)

      expect(ActionMailer::Base.deliveries.last.text_part.body.decoded).to include("l'organisation de SIRET 21750056000016.")
    end

    it "traces the delivery on the agent, with the origin of the call and without name nor phone" do
      described_class.perform_now(membership, organization_name: "Mairie de Paris", origin:)

      expect(Event.sole).to have_attributes(
        eventable: agent,
        event_type: "agent.invited",
        metadata: {
          "api_client" => "systeme-interne",
          "api_client_uid" => "uid-123",
          "request_id" => "req-42",
          "email" => "alice.martin@ville.fr",
          "siret" => "21750056000016",
          "insee_code" => "75056",
          "membership_id" => membership.id
        }
      )
    end

    it "traces the delivery with the origin of a portal administrator, without any API client" do
      administrator = create(:agent, email: "admin@ville.fr")
      portal_origin = {request_id: "req-7", actor_agent_id: administrator.id, actor_email: "admin@ville.fr"}

      described_class.perform_now(membership, organization_name: nil, origin: portal_origin)

      expect(Event.sole).to have_attributes(
        eventable: agent,
        event_type: "agent.invited",
        metadata: {
          "request_id" => "req-7",
          "actor_agent_id" => administrator.id,
          "actor_email" => "admin@ville.fr",
          "email" => "alice.martin@ville.fr",
          "siret" => "21750056000016",
          "insee_code" => "75056",
          "membership_id" => membership.id
        }
      )
    end

    it "traces nothing and lets the error rise when the delivery fails" do
      delivery = instance_double(ActionMailer::MessageDelivery)
      expect(Hubee::AgentMailer).to receive(:invitation).and_return(delivery)
      expect(delivery).to receive(:deliver_now).and_raise(Net::SMTPFatalError.new("550 refused"))

      expect { described_class.perform_now(membership, organization_name: nil, origin:) }
        .to raise_error(Net::SMTPFatalError)
      expect(Event.count).to eq(0)
    end

    it "delivers nothing twice for the same membership" do
      described_class.perform_now(membership, organization_name: nil, origin:)

      expect { described_class.perform_now(membership, organization_name: nil, origin:) }
        .not_to change { [ActionMailer::Base.deliveries.size, Event.count] }
    end

    it "invites an agent already invited for another membership" do
      other_membership = create(:membership, agent:)
      described_class.perform_now(other_membership, organization_name: nil, origin:)

      expect { described_class.perform_now(membership, organization_name: nil, origin:) }
        .to change { ActionMailer::Base.deliveries.size }.by(1)
        .and change { Event.where(event_type: "agent.invited").count }.from(1).to(2)
      expect(Event.order(:id).map { it.metadata["membership_id"] }).to eq([other_membership.id, membership.id])
    end

    it "discards the invitation of a membership deleted before delivery" do
      described_class.perform_later(membership, organization_name: nil, origin:)
      membership.destroy!

      expect { perform_enqueued_jobs }.not_to change { [ActionMailer::Base.deliveries.size, Event.count] }
    end
  end
end
