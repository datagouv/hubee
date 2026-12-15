# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Memberships::Shared::ResolveOrigin do
  describe ".call" do
    it "traces the administrator who adds or updates, and the request" do
      actor = create(:agent, email: "admin@ville.fr")

      result = described_class.call(actor:, request_id: "req-1")

      expect(result).to be_success
      expect(result.origin).to eq({request_id: "req-1", actor_agent_id: actor.id, actor_email: "admin@ville.fr"})
    end
  end
end
