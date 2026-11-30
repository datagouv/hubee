# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::Agents::Update::EnsureNoRefusal do
  describe ".call" do
    def validated(agent, payload) = agent_update_form(agent, payload).tap(&:validate)

    it "lets a request without any reason through" do
      expect(described_class.call(form: validated(habilitated_agent, {}))).to be_success
    end

    it "stops a request with an invalid identity" do
      expect(described_class.call(form: validated(habilitated_agent, {"email" => "alice"}))).to be_failure
    end

    it "stops a request with an invalid element" do
      form = validated(habilitated_agent, {"memberships" => ["x"]})

      expect(described_class.call(form:)).to be_failure
    end

    it "stops a request refused by a check" do
      expect(described_class.call(form: validated(habilitated_agent, {}), refusals: [:email_taken])).to be_failure
    end

    it "stops a request a check could not conclude" do
      expect(described_class.call(form: validated(habilitated_agent, {}), unavailable: true)).to be_failure
    end
  end
end
