# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::Agents::Create::ResolveOrigin do
  describe ".call" do
    it "sets the origin of the traces from the API client and the request" do
      api_client = create(:oauth_application, name: "systeme-interne")

      result = described_class.call(api_client:, request_id: "req-1")

      expect(result).to be_success
      expect(result.origin).to eq({api_client: "systeme-interne", api_client_uid: api_client.uid, request_id: "req-1"})
    end
  end
end
