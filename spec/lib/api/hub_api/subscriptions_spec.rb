# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::HubAPI::Subscriptions do
  describe ".data_stream_codes" do
    # Deux organisations du même SIRET, deux abonnements au même flux : la lecture reste bornée sur le
    # couple, et chaque code n'est rendu qu'une fois.
    it "answers each data stream code the organisation is subscribed to, once" do
      client = HubApiV1::Testing::FakeClient.new
      paris = build_v2_recipient(siret: "21750056000016", code_insee: "75056")
      client.add_subscription(build_v2_subscription(organization: paris, data_stream_code: "CERTDC"))
      client.add_subscription(build_v2_subscription(id: "sub-2", organization: paris, data_stream_code: "AEC", read_package: false))
      client.add_subscription(build_v2_subscription(id: "sub-3", organization: paris, data_stream_code: "CERTDC"))
      client.add_subscription(build_v2_subscription(id: "sub-4", data_stream_code: "DECES",
        organization: build_v2_recipient(siret: "21750056000016", code_insee: "75101")))

      codes = described_class.data_stream_codes(siret: "21750056000016", insee_code: "75056", client:)

      expect(codes).to contain_exactly("CERTDC", "AEC")
    end

    # Hash complet : la lecture doit rester bornée sur le couple, pas sur le seul SIRET.
    it "hands the gem the organisation and its shared client when none is injected" do
      shared = use_hub_api_fake_client
      expect(HubApiV1::V2::Subscription).to receive(:list)
        .with(siret: "21750056000016", code_insee: "75056", client: shared).and_return([])

      expect(described_class.data_stream_codes(siret: "21750056000016", insee_code: "75056")).to eq([])
    end

    {
      "a server error" => HubApiV1::Client::ServerError,
      "a timeout or a refused connection" => HubApiV1::Client::Error,
      "a missing right on the subscriptions" => HubApiV1::Client::ForbiddenError,
      "more subscriptions than the gem serves" => HubApiV1::V2::SubscriptionLimitExceededError
    }.each do |failure, error|
      it "says unavailable on #{failure}, and reports it" do
        expect(HubApiV1::V2::Subscription).to receive(:list).and_raise(error)
        expect(Rails.error).to receive(:report).with(instance_of(error), handled: true)

        expect { described_class.data_stream_codes(siret: "21750056000016", insee_code: "75056") }
          .to raise_error(API::HubAPI::Unavailable, /\A#{error.name} : /)
      end
    end

    it "rejects a blank organisation as a caller bug, neither unknown nor unavailable" do
      expect { described_class.data_stream_codes(siret: "21750056000016", insee_code: "", client: HubApiV1::Testing::FakeClient.new) }
        .to raise_error(ArgumentError, "code_insee is required")
    end
  end
end
