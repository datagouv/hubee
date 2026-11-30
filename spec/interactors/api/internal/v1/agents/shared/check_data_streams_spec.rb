# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::Agents::Shared::CheckDataStreams do
  describe ".call" do
    def validated_form(**attributes)
      build(:api_internal_v1_agent_form, **attributes).tap(&:validate)
    end

    it "lets through every data stream code hub-api knows" do
      client = use_hub_api_fake_client
      expect(HubApiV1::V2::DataStream).to receive(:find).with(code: "CERTDC", client:)
        .and_return(build_v2_data_stream(code: "CERTDC"))
      expect(HubApiV1::V2::DataStream).to receive(:find).with(code: "AEC", client:)
        .and_return(build_v2_data_stream(code: "AEC"))

      result = described_class.call(form: validated_form(data_stream_codes: ["CERTDC", "AEC"]))

      expect(result).to be_success
      expect(result.refusals).to be_nil
      expect(result.unavailable).to be_nil
    end

    it "refuses each unknown code among known ones, after the reasons already found" do
      stub_hub_api_v2_data_stream(code: "CERTDC")
      stub_hub_api_v2_data_stream_not_found(code: "INCONNU")
      stub_hub_api_v2_data_stream_not_found(code: "AUTRE")

      result = described_class.call(
        form: validated_form(data_stream_codes: ["INCONNU", "CERTDC", "AUTRE"]), refusals: [:already_attached]
      )

      expect(result).to be_success
      expect(result.refusals).to eq([
        :already_attached, [:unknown_data_stream, {code: "INCONNU"}], [:unknown_data_stream, {code: "AUTRE"}]
      ])
    end

    # La garde ne connaît pas la forme de la demande : c'est le form qui dit quels codes vérifier. Pour la
    # modification d'un rattachement, CERTDC, déjà accordé, ne l'est pas.
    it "verifies only the codes the form asks to verify" do
      membership = create(:membership).tap { create(:data_stream_access, membership: it, data_stream_code: "CERTDC") }
      agent = Agent.includes(memberships: %i[organization_link data_stream_accesses]).find(membership.agent_id)
      form = API::Internal::V1::AgentUpdateForm.new(agent:, memberships: [
        {"id" => membership.id, "data_stream_codes" => ["CERTDC", "NOUVEAU"]}
      ]).tap(&:validate)
      client = use_hub_api_fake_client
      expect(HubApiV1::V2::DataStream).to receive(:find).with(code: "NOUVEAU", client:)
        .and_return(build_v2_data_stream(code: "NOUVEAU"))

      result = described_class.call(form:)

      expect(result.refusals).to be_nil
      expect(result.unavailable).to be_nil
    end

    # Pour une modification d'agent, chaque entrée porte la position de son élément : le motif y est rangé.
    it "refuses an unknown code on every position carrying it, asking hub-api once" do
      agent = create(:agent)
      create(:membership, agent:).tap { create(:data_stream_access, membership: it, data_stream_code: "CERTDC") }
      form = API::Internal::V1::AgentUpdateForm.new(agent: Agent.includes(memberships: %i[organization_link data_stream_accesses]).find(agent.id), memberships: [
        {"siret" => "21750056000016", "insee_code" => "75056", "role" => "member", "data_stream_codes" => ["INCONNU", "CERTDC"]},
        {"siret" => "21690123400019", "insee_code" => "69123", "role" => "member", "data_stream_codes" => ["INCONNU"]}
      ]).tap(&:validate)
      client = use_hub_api_fake_client
      expect(HubApiV1::V2::DataStream).to receive(:find).with(code: "INCONNU", client:).once
        .and_raise(HubApiV1::V2::DataStreamNotFoundError)
      expect(HubApiV1::V2::DataStream).to receive(:find).with(code: "CERTDC", client:).once
        .and_return(build_v2_data_stream(code: "CERTDC"))

      result = described_class.call(form:)

      expect(result).to be_success
      expect(result.refusals).to eq([
        [:unknown_data_stream, {code: "INCONNU", membership: 0}], [:unknown_data_stream, {code: "INCONNU", membership: 1}]
      ])
    end

    it "asks hub-api once about a code sent twice" do
      expect(HubApiV1::V2::DataStream).to receive(:find).with(hash_including(code: "CERTDC")).once
        .and_return(build_v2_data_stream(code: "CERTDC"))

      expect(described_class.call(form: validated_form(data_stream_codes: ["CERTDC", "CERTDC"]))).to be_success
    end

    it "notes hub-api unavailable without refusing, and logs it" do
      stub_hub_api_v2_data_stream_error(code: "CERTDC")
      expect(Rails.logger).to receive(:error).with(/\ARéférentiel des flux indisponible — /)

      result = described_class.call(form: validated_form)

      expect(result).to be_success
      expect(result.unavailable).to be(true)
      expect(result.refusals).to be_nil
    end

    it "keeps the unknown codes found before hub-api fails, and asks nothing after" do
      client = use_hub_api_fake_client
      expect(HubApiV1::V2::DataStream).to receive(:find).with(code: "INCONNU", client:)
        .and_raise(HubApiV1::V2::DataStreamNotFoundError)
      expect(HubApiV1::V2::DataStream).to receive(:find).with(code: "CERTDC", client:)
        .and_raise(HubApiV1::Client::ServerError)
      expect(HubApiV1::V2::DataStream).not_to receive(:find).with(code: "AEC", client:)

      result = described_class.call(form: validated_form(data_stream_codes: ["INCONNU", "CERTDC", "AEC"]))

      expect(result.refusals).to eq([[:unknown_data_stream, {code: "INCONNU"}]])
      expect(result.unavailable).to be(true)
    end

    # Un administrateur local sans habilitation a accès à tous les flux, sans rien demander.
    it "asks hub-api nothing for a local administrator without habilitation" do
      expect(HubApiV1::V2::DataStream).not_to receive(:find)

      result = described_class.call(form: validated_form(role: "local_administrator", data_stream_codes: []))

      expect(result).to be_success
      expect(result.refusals).to be_nil
    end

    it "asks hub-api about no code at all while one of them is malformed" do
      expect(HubApiV1::V2::DataStream).not_to receive(:find)

      result = described_class.call(form: validated_form(data_stream_codes: ["CERTDC", "AVEC ESPACE"]))

      expect(result).to be_success
      expect(result.refusals).to be_nil
    end
  end
end
