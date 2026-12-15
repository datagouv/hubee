# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Attachments::Show do
  it "hands back the relay of a received piece" do
    delivery = build(:portail_delivery)
    relay = instance_double(Portail::HubAPI::AttachmentRelay)
    agent = create(:agent, first_name: "Alice", last_name: "Martin")
    membership = build(:membership, agent: agent,
      organization_link: build(:organization_link, siret: "12345678901234", insee_code: "75056"))
    expect(Portail::HubAPI::Attachments).to receive(:download)
      .with(delivery: delivery, attachment: delivery.attachments.first,
        filename: "certificat.pdf", author: "Alice MARTIN", siret: "12345678901234", insee_code: "75056",
        agent_id: agent.id)
      .and_return(relay)

    result = described_class.call(delivery: delivery, attachment: delivery.attachments.first,
      membership: membership)

    expect(result).to be_success
    expect(result.relay).to be(relay)
  end
end
