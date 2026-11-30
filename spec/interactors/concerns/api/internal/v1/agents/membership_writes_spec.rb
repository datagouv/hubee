# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::Agents::MembershipWrites do
  # Une étape minimale qui expose ce que le concern lui donne.
  let(:step) do
    Class.new do
      include Interactor
      include API::Internal::V1::Agents::MembershipWrites

      def call
        context.organization_link = find_or_create_organization_link(siret: context.siret, insee_code: context.insee_code)
      end
    end
  end

  describe "#find_or_create_organization_link" do
    it "creates the link of an organization not yet known" do
      result = nil

      expect { result = step.call(siret: "21750056000016", insee_code: "75056") }.to change(OrganizationLink, :count).by(1)
      expect(result.organization_link).to have_attributes(siret: "21750056000016", insee_code: "75056")
    end

    it "reads the existing link of a known organization, creating none" do
      existing = create(:organization_link, siret: "21750056000016", insee_code: "75056")
      result = nil

      expect { result = step.call(siret: "21750056000016", insee_code: "75056") }.not_to change(OrganizationLink, :count)
      expect(result.organization_link).to eq(existing)
    end
  end
end
