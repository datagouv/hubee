# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::Agents::Update::EnsureOrganizationsExist do
  let(:agent) { create(:agent) }
  # Le cas standard : un membre habilité sur un flux.
  let!(:membership) do
    create(:membership, agent:).tap { create(:data_stream_access, membership: it, data_stream_code: "CERTDC") }
  end

  describe ".call" do
    # Comme le controller : les rattachements préchargés avec leur organisation et leurs flux.
    def validated_form(memberships)
      loaded = Agent.includes(memberships: %i[organization_link data_stream_accesses]).find(agent.id)
      API::Internal::V1::AgentUpdateForm.new(agent: loaded, memberships:).tap(&:validate)
    end

    def creation(siret:, insee_code:)
      {"siret" => siret, "insee_code" => insee_code, "role" => "member", "data_stream_codes" => ["CERTDC"]}
    end

    it "lets through every created organisation the referential confirms" do
      stub_hub_api_organization_found(siret: "21750056000016", type: "SI", branch_code: "75056")
      stub_hub_api_organization_found(siret: "21690123400019", type: "SI", branch_code: "69123")

      result = described_class.call(form: validated_form([
        creation(siret: "21750056000016", insee_code: "75056"),
        creation(siret: "21690123400019", insee_code: "69123")
      ]))

      expect(result).to be_success
      expect(result.refusals).to be_nil
      expect(result.unavailable).to be_nil
    end

    it "refuses an organisation unknown to the referential at its position, after the reasons already found" do
      stub_hub_api_organization_found(siret: "21750056000016", type: "SI", branch_code: "75056")
      stub_hub_api_organization_not_found(siret: "21690123400019")

      result = described_class.call(
        form: validated_form([
          {"id" => membership.id, "job_title" => "Archiviste"},
          creation(siret: "21750056000016", insee_code: "75056"),
          creation(siret: "21690123400019", insee_code: "69123")
        ]),
        refusals: [:email_taken]
      )

      expect(result).to be_success
      expect(result.refusals).to eq([:email_taken, [:unknown_organization, {membership: 2}]])
    end

    it "notes an unavailable referential without refusing, logs it, and asks nothing after" do
      stub_hub_api_organization_error(siret: "21750056000016")
      expect(HubApiV1::Organization).not_to receive(:find).with(hash_including(siret: "21690123400019"))
      expect(Rails.logger).to receive(:error).with(/\ARéférentiel des organisations indisponible — /)

      result = described_class.call(form: validated_form([
        creation(siret: "21750056000016", insee_code: "75056"),
        creation(siret: "21690123400019", insee_code: "69123")
      ]))

      expect(result).to be_success
      expect(result.unavailable).to be(true)
      expect(result.refusals).to be_nil
    end

    # L'organisation d'un rattachement existant ne change pas : il n'y a rien à vérifier.
    it "asks the referential nothing without creation, nor about an invalid designation" do
      expect(HubApiV1::Organization).not_to receive(:find)

      result = described_class.call(form: validated_form([
        {"id" => membership.id, "job_title" => "Archiviste"},
        creation(siret: "123", insee_code: "75056")
      ]))

      expect(result).to be_success
      expect(result.refusals).to be_nil
    end
  end
end
