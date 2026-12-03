# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Reauthentications::Complete::CheckVerifiedIdentity do
  def check(acr:, amr: ["mfa"]) = described_class.call(claims: {acr:, amr:})

  it "lets a verified identity with a second factor through" do
    %w[eidas1-mfa eidas2 eidas3].each do |acr|
      expect(check(acr:)).to be_success
    end
  end

  it "fails with identity_not_verified below a verified identity" do
    %w[eidas0-mfa eidas1].each do |acr|
      result = check(acr:)

      expect(result).to be_failure
      expect(result.error).to eq(:identity_not_verified)
    end
  end

  # Un fournisseur qui impose sa propre MFA sans l'attester en niveau : le second facteur est là, pas
  # l'identité vérifiée.
  it "ignores a second factor attested by the method alone" do
    expect(check(acr: "eidas1", amr: ["pwd", "mfa"]).error).to eq(:identity_not_verified)
  end
end
