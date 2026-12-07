# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Deliveries::Index::FetchList do
  let(:membership) do
    create(:membership, :local_administrator,
      organization_link: create(:organization_link, siret: "22770001000019", insee_code: "77372"))
  end

  def criteria(**params) = Portail::Delivery::Criteria.from_params(params)

  # Le couple doit venir du rattachement : pris ailleurs, il ouvrirait une autre structure. Le
  # filtre de flux est celui résolu par l'étape précédente. Hash complet : un paramètre inattendu
  # doit se voir.
  it "asks the upstream for the organisation of the membership, on the resolved filter, criteria and page" do
    list = build(:portail_delivery_list, deliveries: [build(:portail_delivery_summary)])
    expect(Portail::HubAPI::Deliveries).to receive(:list).with(
      siret: "22770001000019", insee_code: "77372", state: "transmitted", data_stream_codes: ["CERTDC"],
      number: nil, transmitted_from: nil, transmitted_to: nil, sort: "transmitted_at", direction: "desc",
      page: 1, per_page: described_class::PER_PAGE
    ).and_return(list)

    result = described_class.call(membership: membership, criteria: criteria, requested_data_streams: ["CERTDC"], page: 1)

    expect(result).to be_success
    expect(result.list).to eq(list)
  end

  it "passes the state, the number, the period, the sort and the page along, as the URL says them" do
    expect(Portail::HubAPI::Deliveries).to receive(:list).with(
      siret: "22770001000019", insee_code: "77372", state: "done", data_stream_codes: ["CERTDC"],
      number: "ID22026", transmitted_from: "2026-08-01", transmitted_to: "2026-08-31",
      sort: "updated_at", direction: "asc", page: 2, per_page: described_class::PER_PAGE
    ).and_return(build(:portail_delivery_list))

    result = described_class.call(membership: membership,
      criteria: criteria(statut: "done", numero: "ID22026", du: "2026-08-01", au: "2026-08-31",
        tri: "updated_at", ordre: "asc"),
      requested_data_streams: ["CERTDC"], page: 2)

    expect(result).to be_success
  end

  # Un périmètre vide ne part jamais en aval, quelle que soit l'étape qui appelle : celle-ci le
  # vérifie elle-même, pour rester réutilisable seule. Un membre enregistré a toujours une
  # habilitation (Membership#member_habilitated) : la défense s'éprouve sur un rattachement construit.
  it "fails without calling the upstream when the membership has no access" do
    expect(Portail::HubAPI::Deliveries).not_to receive(:list)

    result = described_class.call(membership: build(:membership, data_stream_codes: []), criteria: criteria,
      requested_data_streams: [], page: 1)

    expect(result).to be_failure
    expect(result.error).to eq(:no_habilitation)
  end

  # L'amont refuserait la période sous un motif générique : le portail la refuse avant, sous le sien.
  it "fails with an inverted period without calling the upstream when the end precedes the start" do
    expect(Portail::HubAPI::Deliveries).not_to receive(:list)

    result = described_class.call(membership: membership, criteria: criteria(du: "2026-06-10", au: "2026-06-01"),
      requested_data_streams: ["CERTDC"], page: 1)

    expect(result).to be_failure
    expect(result.error).to eq(:inverted_period)
  end

  # L'amont accepterait cet état : le refus est celui du portail, avant tout appel, et il se
  # lit comme un refus amont, même erreur.
  it "fails as an invalid request without calling the upstream for a state the portal does not serve" do
    expect(Portail::HubAPI::Deliveries).not_to receive(:list)

    result = described_class.call(membership: membership, criteria: criteria(statut: "integration_error"),
      requested_data_streams: ["CERTDC"], page: 1)

    expect(result).to be_failure
    expect(result.error).to eq(:invalid_request)
  end

  # `inspect` : le message amont cite le paramètre refusé, qui vient de l'URL. Sur le tri :
  # l'état, lui, est tranché par le portail avant l'appel.
  it "fails as an invalid request, logged, when the upstream refuses a parameter" do
    expect(Portail::HubAPI::Deliveries).to receive(:list)
      .and_raise(Portail::HubAPI::InvalidRequest, "sort: n-importe-quoi")

    result = nil
    events = capture_semantic_logger_events do
      result = described_class.call(membership: membership, criteria: criteria(tri: "n-importe-quoi"),
        requested_data_streams: ["CERTDC"], page: 1)
    end

    expect(result).to be_failure
    expect(result.error).to eq(:invalid_request)
    expect(events).to include(be_a_semantic_logger_event(
      level: :info, message: 'Filtre de télédossiers refusé — "sort: n-importe-quoi"'
    ))
  end

  # La panne est signalée par la couche de traduction : ici, seulement le journal et l'échec.
  it "fails as unavailable, logged, when the upstream is failing" do
    expect(Portail::HubAPI::Deliveries).to receive(:list).and_raise(Portail::HubAPI::Unavailable)

    result = nil
    events = capture_semantic_logger_events do
      result = described_class.call(membership: membership, criteria: criteria, requested_data_streams: ["CERTDC"],
        page: 1)
    end

    expect(result).to be_failure
    expect(result.error).to eq(:unavailable)
    expect(events).to include(be_a_semantic_logger_event(level: :error, message_includes: "Télédossiers indisponibles"))
  end
end
