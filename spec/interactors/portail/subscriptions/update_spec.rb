# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Subscriptions::Update do
  let(:membership) { create(:membership, :local_administrator) }
  let(:subscription) { build(:portail_subscription, membership: membership, read_package: false, access_mode: nil) }
  let(:settings) do
    Portail::SubscriptionSettingsForm.new(subscription_detail: build(:portail_subscription_detail, subscription:),
      proposed_editors: [], activation: "reading", access_mode: "portal")
  end

  def call = described_class.call(membership: membership, settings: settings, request_id: "req-1")

  it "hands back the subscription detail the upstream recorded, the change traced" do
    subscription_detail = build(:portail_subscription_detail)
    expect(Portail::HubAPI::Subscriptions).to receive(:update).and_return(subscription_detail)

    result = nil
    expect { result = call }.to change(Event, :count).by(1)

    expect(result).to be_success
    expect(result.subscription_detail).to eq(subscription_detail)
  end

  # Rien n'a été modifié, rien n'est tracé.
  it "records nothing when the upstream refuses" do
    expect(Portail::HubAPI::Subscriptions).to receive(:update)
      .and_raise(Portail::HubAPI::SubscriptionUpdateRefused.new("refused", reason: :access_mode_required))

    result = nil
    expect { result = call }.not_to change(Event, :count)

    expect(result.error).to eq(:refused)
    expect(result.reason).to eq(:access_mode_required)
  end
end
