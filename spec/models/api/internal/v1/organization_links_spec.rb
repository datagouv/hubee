# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::OrganizationLinks do
  describe ".find_or_create!" do
    it "creates the link of an organisation's first agent" do
      link = nil
      expect { link = described_class.find_or_create!(siret: "21750056000016", insee_code: "75056") }
        .to change(OrganizationLink, :count).by(1)

      expect(link).to have_attributes(persisted?: true, siret: "21750056000016", insee_code: "75056")
    end

    it "finds the link an earlier agent created" do
      existing = OrganizationLink.create!(siret: "21750056000016", insee_code: "75056")

      expect(described_class.find_or_create!(siret: "21750056000016", insee_code: "75056")).to eq(existing)
      expect(OrganizationLink.count).to eq(1)
    end

    # Commité par un appel simultané après la recherche : la validation d'unicité le voit, il est relu.
    it "reads the link committed meanwhile, that the validation finds taken" do
      existing = OrganizationLink.create!(siret: "21750056000016", insee_code: "75056")
      taken = OrganizationLink.new(siret: "21750056000016", insee_code: "75056").tap(&:validate)
      expect(OrganizationLink).to receive(:find_or_create_by!).and_raise(ActiveRecord::RecordInvalid.new(taken))

      expect(described_class.find_or_create!(siret: "21750056000016", insee_code: "75056")).to eq(existing)
    end

    it "raises any other invalidity" do
      expect { described_class.find_or_create!(siret: "123", insee_code: "75056") }
        .to raise_error(ActiveRecord::RecordInvalid)
    end
  end
end
