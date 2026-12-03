# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Access::SecondFactor do
  describe ".satisfied?" do
    it "accepts the levels that attest a second factor, and only them" do
      expect(described_class.satisfied?(acr: "eidas1")).to be(false)
      expect(described_class.satisfied?(acr: "eidas0-mfa")).to be(true)
      expect(described_class.satisfied?(acr: "eidas1-mfa")).to be(true)
      expect(described_class.satisfied?(acr: "eidas2")).to be(true)
    end

    # Certains fournisseurs d'identité imposent leur propre MFA sans être qualifiés pour
    # l'attester en niveau : l'acr reste eidas1, l'amr du jeton vérifié en témoigne.
    it "accepts a second factor the identity provider imposed on its own" do
      expect(described_class.satisfied?(acr: "eidas1", amr: ["pwd", "mfa"])).to be(true)
      expect(described_class.satisfied?(acr: "eidas1", amr: ["pwd"])).to be(false)
    end
  end
end
