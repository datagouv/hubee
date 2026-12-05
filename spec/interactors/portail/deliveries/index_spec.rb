# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Deliveries::Index do
  # Le cas standard : un membre habilité. Ses flux sont connus en base ; les abonnements ne
  # servent qu'à les nommer.
  it "hands back the list of the membership, the data streams it may filter on and their names" do
    membership = create(:membership, data_stream_codes: ["CERTDC"])
    list = build(:portail_delivery_list, deliveries: [build(:portail_delivery_summary)])
    expect(Portail::HubAPI::Deliveries).to receive(:list).and_return(list)
    expect(Portail::HubAPI::Subscriptions).to receive(:list).and_return(build(:portail_subscription_list,
      subscriptions: [build(:portail_subscription, data_stream_name: "Certificat de décès électronique")]))

    result = described_class.call(membership: membership,
      criteria: Portail::Delivery::Criteria.from_params({statut: "done"}), page: 1)

    expect(result).to be_success
    expect(result.list).to eq(list)
    expect(result.selectable_data_streams).to eq(["CERTDC"])
    expect(result.data_stream_names).to eq({"CERTDC" => "Certificat de décès électronique"})
  end

  # Le refus de l'organizer entier : la première étape le rend, aucun télédossier n'est demandé.
  it "refuses a member habilitated only on a data stream received through the API before listing anything" do
    expect(Portail::HubAPI::Subscriptions).to receive(:list).and_return(build(:portail_subscription_list,
      subscriptions: [build(:portail_subscription, data_stream_code: "DEMO_API", access_mode: "api")]))
    expect(Portail::HubAPI::Deliveries).not_to receive(:list)

    result = described_class.call(membership: create(:membership, data_stream_codes: ["DEMO_API"]),
      criteria: Portail::Delivery::Criteria.from_params({}), page: 1)

    expect(result).to be_failure
    expect(result.error).to eq(:no_habilitation)
  end
end
