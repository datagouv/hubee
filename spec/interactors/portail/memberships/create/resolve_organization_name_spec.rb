# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Memberships::Create::ResolveOrganizationName do
  describe ".call" do
    def membership
      build_stubbed(:organization_link, siret: "21750056000016", insee_code: "75056")
        .memberships.build(email: "alice.martin@ville.fr", data_stream_codes: ["CERTDC"])
    end

    it "names the organisation of the membership as the referential does" do
      expect(Hubee::HubAPI::Organizations).to receive(:find).with(siret: "21750056000016", insee_code: "75056")
        .and_return(Hubee::Organization.new(name: "Mairie de Paris"))

      result = described_class.call(membership:)

      expect(result).to be_success
      expect(result.organization_name).to eq("Mairie de Paris")
    end

    [Hubee::HubAPI::NotFound, Hubee::HubAPI::Unavailable].each do |error|
      it "goes on without a name when the referential answers #{error.name.demodulize}" do
        expect(Hubee::HubAPI::Organizations).to receive(:find).and_raise(error)

        result = described_class.call(membership:)

        expect(result).to be_success
        expect(result.organization_name).to be_nil
      end
    end
  end
end
