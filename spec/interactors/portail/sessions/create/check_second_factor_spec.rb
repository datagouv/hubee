# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Sessions::Create::CheckSecondFactor do
  it "lets the session through when the level attests a second factor" do
    expect(described_class.call(claims: {acr: "eidas0-mfa", amr: ["pwd"]})).to be_success
  end

  # Le FI a imposé sa propre MFA sans être qualifié pour l'attester en niveau.
  it "lets the session through when the identity provider already imposed a second factor" do
    expect(described_class.call(claims: {acr: "eidas1", amr: ["pwd", "mfa"]})).to be_success
  end

  it "refuses a single-factor authentication outright" do
    result = described_class.call(claims: {acr: "eidas1", amr: ["pwd"]})

    expect(result).to be_failure
    expect(result.error).to eq(:second_factor_required)
  end
end
