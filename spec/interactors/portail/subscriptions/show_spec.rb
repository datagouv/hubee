# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Subscriptions::Show do
  it "hands back the subscription detail found for the membership" do
    membership = create(:membership, :local_administrator)
    subscription_detail = build(:portail_subscription_detail)
    expect(Portail::HubAPI::Subscriptions).to receive(:find).and_return(subscription_detail)

    result = described_class.call(membership: membership, id: "an-id")

    expect(result).to be_success
    expect(result.subscription_detail).to eq(subscription_detail)
  end
end
