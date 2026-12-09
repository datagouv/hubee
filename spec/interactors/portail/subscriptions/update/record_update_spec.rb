# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Subscriptions::Update::RecordUpdate do
  let(:agent) { create(:agent, email: "admin@commune.fr") }
  let(:membership) do
    create(:membership, :local_administrator, agent: agent,
      organization_link: create(:organization_link, siret: "22770001000019", insee_code: "77372"))
  end
  # L'abonnement lu, avant la saisie : la trace dit d'où l'on part.
  let(:subscription) { build(:portail_subscription, membership: membership, read_package: false, access_mode: nil) }
  let(:settings) do
    Portail::SubscriptionSettingsForm.new(activation: "reading", access_mode: "portal", proposed_editors: [],
      subscription_detail: build(:portail_subscription_detail, subscription:,
        delivery_email_configuration: build(:portail_delivery_email_configuration, frequency: "none", recipients: [])))
  end
  let(:activated_at) { Time.zone.local(2026, 12, 5, 10, 30) }
  let(:subscription_detail) do
    build(:portail_subscription_detail, subscription: build(:portail_subscription, membership: membership,
      read_package: true, read_package_from: activated_at, access_mode: "portal"),
      delivery_email_configuration: build(:portail_delivery_email_configuration, frequency: "daily",
        recipients: ["a@commune.fr", "b@commune.fr"]))
  end

  def call = described_class.call(membership: membership, settings: settings, subscription_detail: subscription_detail,
    request_id: "req-1")

  # Avant : ce qui était lu ; après : ce que l'amont a enregistré. Agent et organisation recopiés
  # pour survivre à leur suppression.
  it "records who changed what, before and after" do
    expect { call }.to change(Event, :count).by(1)

    event = Event.last
    expect(event).to have_attributes(eventable: membership, event_type: "subscription.updated")
    expect(event.metadata).to eq(
      "agent_id" => agent.id, "email" => "admin@commune.fr", "siret" => "22770001000019",
      "insee_code" => "77372", "subscription_id" => subscription.id, "data_stream_code" => "CERTDC",
      "request_id" => "req-1",
      "before" => {"read_package" => false, "read_package_from" => nil, "access_mode" => nil,
                   "notification_frequency" => "none", "notification_recipients" => [],
                   "editor_siret" => nil, "editor_insee_code" => nil},
      "after" => {"read_package" => true, "read_package_from" => "2026-12-05T09:30:00Z", "access_mode" => "portal",
                  "notification_frequency" => "daily", "notification_recipients" => ["a@commune.fr", "b@commune.fr"],
                  "editor_siret" => nil, "editor_insee_code" => nil},
      "requested" => {"read_package" => true, "read_package_from" => nil, "access_mode" => "portal"}
    )
  end

  # La lecture ne sert l'éditeur qu'en mode API : sans les réglages demandés, passer au portail
  # se lirait comme un retrait de l'éditeur.
  it "records the editor before and after, and the settings asked for" do
    arpege = build(:portail_delegation, editor_siret: "35142130000036", editor_insee_code: "44109", editor_name: "ARPÈGE")
    api = build(:portail_subscription, membership: membership, access_mode: "api")
    internal_solution = build(:portail_editor, :internal_solution)
    designating_settings = Portail::SubscriptionSettingsForm.new(access_mode: "api", editor: internal_solution.key,
      proposed_editors: [internal_solution],
      subscription_detail: build(:portail_subscription_detail, subscription: api, delegation: arpege))
    designated_subscription_detail = build(:portail_subscription_detail, subscription: api,
      delegation: build(:portail_delegation, editor_siret: "00000000000000", editor_insee_code: "00000"))

    described_class.call(membership:, settings: designating_settings,
      subscription_detail: designated_subscription_detail, request_id: "req-1")

    expect(Event.sole.metadata.values_at("before", "after").map { it.slice("editor_siret", "editor_insee_code") }).to eq([
      {"editor_siret" => "35142130000036", "editor_insee_code" => "44109"},
      {"editor_siret" => "00000000000000", "editor_insee_code" => "00000"}
    ])
    expect(Event.sole.metadata["requested"]).to eq("delegation" => {
      "editor_siret" => "00000000000000", "editor_insee_code" => "00000", "editor_name" => "Solution interne"
    })
  end

  it "records the asked instant in UTC, and the delivery emails in the words of the reading" do
    scheduling_settings = Portail::SubscriptionSettingsForm.new(activation: "scheduled", activation_date: "2026-12-24",
      notification_frequency: "daily", notification_recipients: ["a@commune.fr"], proposed_editors: [],
      subscription_detail: build(:portail_subscription_detail,
        subscription: build(:portail_subscription, membership:, read_package: false)))

    described_class.call(membership:, settings: scheduling_settings, subscription_detail:, request_id: "req-1")

    expect(Event.sole.metadata["requested"]).to eq(
      "read_package" => false, "read_package_from" => "2026-12-23T23:00:00Z",
      "delivery_email_configuration" => {"frequency" => "daily", "recipients" => ["a@commune.fr"]}
    )
  end

  # Le détail rendu par l'amont sert encore après la trace : l'instant n'y change pas de fuseau.
  it "leaves the instants it records in their time zone" do
    expect { call }.not_to change { subscription_detail.subscription.read_package_from.utc_offset }
  end

  it "logs the change without personal data" do
    events = capture_semantic_logger_events { call }

    expect(events).to include(be_a_semantic_logger_event(
      level: :info, message: "Abonnement modifié",
      payload: {subscription_id: subscription.id, membership_id: membership.id, agent_id: agent.id}
    ))
  end
end
