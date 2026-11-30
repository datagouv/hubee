# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::Agents::Update::CheckEmailAvailability do
  describe ".call" do
    def validated(agent, payload) = agent_update_form(agent, payload).tap(&:validate)

    it "refuses an address another agent carries" do
      create(:agent, email: "bob.durand@ville.fr")

      result = described_class.call(form: validated(habilitated_agent, {"email" => "Bob.Durand@ville.fr"}))

      expect(result).to be_success
      expect(result.refusals).to eq([:email_taken])
    end

    it "lets through a free address" do
      result = described_class.call(form: validated(habilitated_agent, {"email" => "a.martin@ville.fr"}))

      expect(result).to be_success
      expect(result.refusals).to be_nil
    end

    it "does not look up the agent's own address sent back" do
      agent = habilitated_agent
      expect(Agent).not_to receive(:where)

      result = described_class.call(form: validated(agent, {"email" => "ALICE.martin@ville.fr"}))

      expect(result.refusals).to be_nil
    end
  end
end
