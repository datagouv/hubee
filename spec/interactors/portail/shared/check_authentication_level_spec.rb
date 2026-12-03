# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Shared::CheckAuthenticationLevel do
  subject(:result) { described_class.call(claims: {acr: acr}) }

  context "when the level certifies the organisational link" do
    let(:acr) { "eidas1" }

    it "succeeds" do
      expect(result).to be_success
    end
  end

  context "when the level is eidas0 without a second factor" do
    let(:acr) { "eidas0" }

    it "fails with insufficient_authentication_level" do
      expect(result).to be_failure
      expect(result.error).to eq(:insufficient_authentication_level)
    end
  end

  context "when the identity is declared and a second factor protects it" do
    let(:acr) { "eidas0-mfa" }

    it "succeeds" do
      expect(result).to be_success
    end
  end

  context "when the level is absent" do
    let(:acr) { nil }

    it "fails with insufficient_authentication_level" do
      expect(result).to be_failure
      expect(result.error).to eq(:insufficient_authentication_level)
    end
  end
end
