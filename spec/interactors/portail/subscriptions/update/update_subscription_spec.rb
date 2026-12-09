# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Subscriptions::Update::UpdateSubscription do
  let(:membership) do
    create(:membership, :local_administrator,
      organization_link: create(:organization_link, siret: "22770001000019", insee_code: "77372"))
  end
  let(:subscription) { build(:portail_subscription, membership: membership, read_package: false, access_mode: nil) }
  let(:settings) do
    Portail::SubscriptionSettingsForm.new(subscription_detail: build(:portail_subscription_detail, subscription:),
      proposed_editors: [], activation: "reading", access_mode: "portal")
  end
  let(:subscription_detail) { build(:portail_subscription_detail) }

  def call = described_class.call(membership: membership, settings: settings)

  # Le couple vient du rattachement, les réglages de la saisie : seulement ce qui a changé.
  it "sends what the form changed, within the organisation of the membership" do
    expect(Portail::HubAPI::Subscriptions).to receive(:update)
      .with(id: subscription.id, siret: "22770001000019", insee_code: "77372",
        read_package: true, read_package_from: nil, access_mode: "portal")
      .and_return(subscription_detail)

    result = call

    expect(result).to be_success
    expect(result.subscription_detail).to eq(subscription_detail)
  end

  # La liste en cache nourrit les badges et le filtre des télédossiers : relue à la prochaine lecture.
  it "forgets the cached list of the organisation once written" do
    expect(Portail::HubAPI::Subscriptions).to receive(:update).and_return(subscription_detail)
    expect(Portail::HubAPI::Subscriptions).to receive(:expire).with(siret: "22770001000019", insee_code: "77372")

    call
  end

  it "fails as not found, logged, when the upstream no longer finds the subscription" do
    expect(Portail::HubAPI::Subscriptions).to receive(:update).and_raise(Portail::HubAPI::NotFound)

    result = nil
    events = capture_semantic_logger_events { result = call }

    expect(result).to be_failure
    expect(result.error).to eq(:not_found)
    expect(events).to include(be_a_semantic_logger_event(
      level: :info, message: "Abonnement introuvable en amont à la modification",
      payload_includes: {subscription_id: subscription.id}
    ))
  end

  # Un refus de l'amont, motif compris : le formulaire le montre, rien n'est écrit en cache.
  it "fails as refused with the upstream reason, logged, the cache kept" do
    expect(Portail::HubAPI::Subscriptions).to receive(:update)
      .and_raise(Portail::HubAPI::SubscriptionUpdateRefused.new("refused", reason: :another_active_subscription))
    expect(Portail::HubAPI::Subscriptions).not_to receive(:expire)

    result = nil
    events = capture_semantic_logger_events { result = call }

    expect(result).to be_failure
    expect(result.error).to eq(:refused)
    expect(result.reason).to eq(:another_active_subscription)
    expect(events).to include(be_a_semantic_logger_event(
      level: :info, message: "Modification d'abonnement refusée en amont",
      payload_includes: {subscription_id: subscription.id, reason: :another_active_subscription}
    ))
  end

  # Le formulaire a validé la saisie : un argument que la gem refuse encore serait un bug d'appel. Ce
  # n'est pas une panne, et rien n'a été écrit.
  it "fails as refused for an unknown reason when the gem refuses an argument" do
    expect(Portail::HubAPI::Subscriptions).to receive(:update).and_raise(Portail::HubAPI::InvalidRequest)

    result = call

    expect(result).to be_failure
    expect(result.error).to eq(:refused)
    expect(result.reason).to eq(:unknown)
  end

  # Un délai dépassé a peut-être abouti en amont : la liste en cache ne doit pas affirmer l'état d'avant.
  it "fails as unavailable when the upstream is failing, the cached list forgotten" do
    expect(Portail::HubAPI::Subscriptions).to receive(:update).and_raise(Portail::HubAPI::Unavailable)
    expect(Portail::HubAPI::Subscriptions).to receive(:expire).with(siret: "22770001000019", insee_code: "77372")

    result = call

    expect(result).to be_failure
    expect(result.error).to eq(:unavailable)
  end
end
