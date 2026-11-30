# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::Agents::Shared::CheckDataStreams do
  describe ".call" do
    # Le form d'une modification, réduit au contrat de l'étape : plusieurs rattachements à vérifier.
    def multi_entry_form(entries) = Struct.new(:data_stream_entries).new(entries)

    def validated_form(**attributes)
      build(:api_internal_v1_agent_create_form, **attributes).tap(&:validate)
    end

    it "lets through every data stream code hub-api knows" do
      client = use_hub_api_fake_client
      expect(HubApiV1::V2::DataStream).to receive(:find).with(code: "CERTDC", client:)
        .and_return(build_v2_data_stream(code: "CERTDC"))
      expect(HubApiV1::V2::DataStream).to receive(:find).with(code: "AEC", client:)
        .and_return(build_v2_data_stream(code: "AEC"))
      form = validated_form(data_stream_codes: ["CERTDC", "AEC"])

      result = described_class.call(form:)

      expect(result).to be_success
      expect(form.errors).to be_empty
      expect(result.unavailable).to be_nil
    end

    it "refuses each unknown code among known ones" do
      stub_hub_api_v2_data_stream(code: "CERTDC")
      stub_hub_api_v2_data_stream_not_found(code: "INCONNU")
      stub_hub_api_v2_data_stream_not_found(code: "AUTRE")
      form = validated_form(data_stream_codes: ["INCONNU", "CERTDC", "AUTRE"])

      result = described_class.call(form:)

      expect(result).to be_success
      expect(form.errors.details).to eq(data_stream_codes: [
        {error: :unknown_data_stream, code: "INCONNU"}, {error: :unknown_data_stream, code: "AUTRE"}
      ])
    end

    it "asks hub-api once about a code sent twice" do
      expect(HubApiV1::V2::DataStream).to receive(:find).with(hash_including(code: "CERTDC")).once
        .and_return(build_v2_data_stream(code: "CERTDC"))

      expect(described_class.call(form: validated_form(data_stream_codes: ["CERTDC", "CERTDC"]))).to be_success
    end

    it "asks hub-api once about a code carried by two entries and refuses it on both" do
      client = use_hub_api_fake_client
      expect(HubApiV1::V2::DataStream).to receive(:find).with(code: "INCONNU", client:).once
        .and_raise(HubApiV1::V2::DataStreamNotFoundError)
      expect(HubApiV1::V2::DataStream).to receive(:find).with(code: "CERTDC", client:).once
        .and_return(build_v2_data_stream(code: "CERTDC"))
      first = validated_form(data_stream_codes: ["INCONNU"])
      second = validated_form(data_stream_codes: ["CERTDC", "INCONNU"])

      result = described_class.call(form: multi_entry_form([first, second]))

      expect(result).to be_success
      expect(first.errors.details).to eq(data_stream_codes: [{error: :unknown_data_stream, code: "INCONNU"}])
      expect(second.errors.details).to eq(data_stream_codes: [{error: :unknown_data_stream, code: "INCONNU"}])
    end

    it "notes hub-api unavailable without refusing, and logs it" do
      stub_hub_api_v2_data_stream_error(code: "CERTDC")
      expect(Rails.logger).to receive(:error).with(/\ARéférentiel des flux indisponible — /)
      form = validated_form

      result = described_class.call(form:)

      expect(result).to be_success
      expect(result.unavailable).to be(true)
      expect(form.errors).to be_empty
    end

    it "keeps the unknown codes found before hub-api fails, and asks nothing after" do
      client = use_hub_api_fake_client
      expect(HubApiV1::V2::DataStream).to receive(:find).with(code: "INCONNU", client:)
        .and_raise(HubApiV1::V2::DataStreamNotFoundError)
      expect(HubApiV1::V2::DataStream).to receive(:find).with(code: "CERTDC", client:)
        .and_raise(HubApiV1::Client::ServerError)
      expect(HubApiV1::V2::DataStream).not_to receive(:find).with(code: "AEC", client:)
      form = validated_form(data_stream_codes: ["INCONNU", "CERTDC", "AEC"])

      result = described_class.call(form:)

      expect(form.errors.details).to eq(data_stream_codes: [{error: :unknown_data_stream, code: "INCONNU"}])
      expect(result.unavailable).to be(true)
    end

    # Un administrateur local sans habilitation a accès à tous les flux, sans rien demander.
    it "asks hub-api nothing for a local administrator without habilitation" do
      expect(HubApiV1::V2::DataStream).not_to receive(:find)
      form = validated_form(role: "local_administrator", data_stream_codes: [])

      result = described_class.call(form:)

      expect(result).to be_success
      expect(form.errors).to be_empty
    end

    it "asks hub-api about no code at all while one of them is malformed" do
      expect(HubApiV1::V2::DataStream).not_to receive(:find)
      form = validated_form(data_stream_codes: ["CERTDC", "AVEC ESPACE"])

      result = described_class.call(form:)

      expect(result).to be_success
      expect(form.errors.details).to eq(data_stream_codes: [{error: :invalid_code, code: "AVEC ESPACE"}])
    end
  end
end
