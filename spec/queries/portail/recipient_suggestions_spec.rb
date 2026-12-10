# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::RecipientSuggestions do
  describe ".for" do
    let(:link) { create(:organization_link) }

    def member(email, *traits, link: self.link, **attributes)
      create(:membership, *traits, organization_link: link, agent: create(:agent, email:), **attributes)
    end

    it "suggests the active agents of the organisation whose habilitations cover the data stream, by address" do
      member("membre@commune.fr", data_stream_codes: ["CERTDC"])
      member("admin@commune.fr", :local_administrator)
      member("admin-certdc@commune.fr", :local_administrator, data_stream_codes: ["CERTDC"])

      expect(described_class.for(link, "CERTDC")).to eq(["admin-certdc@commune.fr", "admin@commune.fr", "membre@commune.fr"])
    end

    it "leaves out the agents habilitated on another data stream, even a local administrator" do
      member("autre-flux@commune.fr", data_stream_codes: ["AEC"])
      member("admin-autre-flux@commune.fr", :local_administrator, data_stream_codes: ["AEC"])

      expect(described_class.for(link, "CERTDC")).to eq([])
    end

    it "leaves out an inactive membership and the agents of another organisation" do
      member("inactif@commune.fr", data_stream_codes: ["CERTDC"], active: false)
      member("ailleurs@commune.fr", link: create(:organization_link), data_stream_codes: ["CERTDC"])

      expect(described_class.for(link, "CERTDC")).to eq([])
    end
  end
end
