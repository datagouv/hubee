# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::MembershipRejection do
  describe "#errors" do
    it "words its single reason, on keys that are not attributes of a membership" do
      destroy = described_class.new({"_destroy" => 1}, :_destroy, :inclusion, value: 1).tap(&:validate)
      unknown = described_class.new({"id" => "0190"}, :id, :unknown).tap(&:validate)
      not_an_object = described_class.new("x", :base, :not_an_object).tap(&:validate)

      expect(destroy.errors.details).to eq(_destroy: [{error: :inclusion, value: 1}])
      expect(destroy.errors.to_hash).to eq(_destroy: ["doit être le booléen JSON true ou false"])
      expect(unknown.errors.to_hash).to eq(id: ["ne désigne aucun rattachement de cet agent"])
      expect(not_an_object.errors.to_hash).to eq(base: ["doit être un objet"])
    end
  end
end
