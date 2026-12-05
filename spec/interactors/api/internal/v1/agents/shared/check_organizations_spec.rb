# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::Agents::Shared::CheckOrganizations do
  describe ".call" do
    # Le form d'une modification, réduit au contrat de l'étape : plusieurs rattachements à vérifier.
    def multi_membership_form(entries) = Struct.new(:new_memberships).new(entries)

    def validated_form(**attributes)
      build(:api_internal_v1_agent_create_form, **attributes).tap(&:validate)
    end

    it "refuses an organisation the V2 knows once the referential no longer has it" do
      create(:organization_link, siret: "21750056000016", insee_code: "75056")
      stub_hub_api_organization_not_found(siret: "21750056000016")
      form = validated_form

      result = described_class.call(form:)

      expect(result).to be_success
      expect(result.refusals).to eq([[:unknown_organization, {on: form}]])
      expect(form.errors).to be_empty
    end

    it "lets through an organisation unknown to the V2 that the referential confirms, keeping its name" do
      stub_hub_api_organization_found(
        siret: "21750056000016", type: "SI", branch_code: "75056",
        record: build_organization_record(name: "Mairie de Paris", siret: "21750056000016", type: "SI", branch_code: "75056")
      )
      form = validated_form

      result = described_class.call(form:)

      expect(result).to be_success
      expect(form.organization_name).to eq("Mairie de Paris")
      expect(form.errors).to be_empty
      expect(result.unavailable).to be_nil
    end

    {"without one" => nil, "with an empty one" => "", "with a blank one" => " "}.each do |kind, name|
      it "keeps the name as the referential gives it for an organisation it confirms #{kind}" do
        stub_hub_api_organization_found(
          siret: "21750056000016", type: "SI", branch_code: "75056",
          record: build_organization_record(name:, siret: "21750056000016", type: "SI", branch_code: "75056")
        )
        form = validated_form

        result = described_class.call(form:)

        expect(result).to be_success
        expect(form.organization_name).to eq(name)
        expect(form.errors).to be_empty
      end
    end

    it "checks every new membership, refusing only the unknown organisation" do
      stub_hub_api_organization_found(siret: "21750056000016", type: "SI", branch_code: "75056")
      stub_hub_api_organization_not_found(siret: "21130055300016")
      known = validated_form
      unknown = validated_form(siret: "21130055300016", insee_code: "13055")

      result = described_class.call(form: multi_membership_form([known, unknown]))

      expect(result).to be_success
      expect(result.refusals).to eq([[:unknown_organization, {on: unknown}]])
      expect(known.errors).to be_empty
      expect(unknown.errors).to be_empty
    end

    it "notes an unavailable referential without refusing, logs it and asks nothing more" do
      stub_hub_api_organization_error(siret: "21750056000016")
      expect(Rails.logger).to receive(:error).with(/\ARéférentiel des organisations indisponible — /).once
      first = validated_form
      second = validated_form(siret: "21130055300016", insee_code: "13055")

      result = described_class.call(form: multi_membership_form([first, second]))

      expect(result).to be_success
      expect(result.unavailable).to be(true)
      expect(result.refusals).to be_nil
      expect(first.errors).to be_empty
      expect(second.errors).to be_empty
    end

    it "does not ask the referential about an invalid designation" do
      expect(Hubee::HubAPI::Organizations).not_to receive(:find)
      form = validated_form(siret: "123")

      result = described_class.call(form:)

      expect(result).to be_success
      expect(form.errors.details).to eq(siret: [{error: :invalid, value: "123"}])
    end
  end
end
