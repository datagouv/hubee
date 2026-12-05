# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Reauthentications::Complete::CheckVerifiedIdentity do
  def check(acr:, amr: ["mfa"], level: :very_sensitive) = described_class.call(claims: {acr:, amr:}, level:)

  it "lets a verified identity with a second factor through" do
    %w[eidas1-mfa eidas2 eidas3].each do |acr|
      expect(check(acr:)).to be_success
    end
  end

  # Un fournisseur qui impose sa propre MFA sans pouvoir l'attester en niveau.
  it "lets eidas1 through when the method attests a second factor" do
    expect(check(acr: "eidas1", amr: ["pwd", "mfa"])).to be_success
  end

  it "fails with identity_not_verified below a verified identity" do
    [["eidas0-mfa", ["mfa"]], ["eidas1", ["pwd"]], ["eidas0", ["mfa"]]].each do |acr, amr|
      result = check(acr:, amr:)

      expect(result).to be_failure
      expect(result.error).to eq(:identity_not_verified)
    end
  end

  # Le niveau sensible se contente du second facteur, jugé ensuite (Shared::CheckSecondFactor).
  it "leaves a sensitive reauthentication to the second factor" do
    expect(check(acr: "eidas0-mfa", level: :sensitive)).to be_success
  end

  # Un niveau oublié par l'appelant ne doit rien relâcher.
  it "demands a verified identity when no level is given" do
    result = described_class.call(claims: {acr: "eidas0-mfa", amr: ["mfa"]})

    expect(result).to be_failure
    expect(result.error).to eq(:identity_not_verified)
  end
end
