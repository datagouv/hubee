# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::Agents::Shared::EnsureNoRefusal do
  describe ".call" do
    it "lets a request without any reason through" do
      form = build(:api_internal_v1_agent_form).tap(&:validate)

      expect(described_class.call(form:)).to be_success
    end

    it "stops a request with an invalid field" do
      form = build(:api_internal_v1_agent_form, email: "").tap(&:validate)

      expect(described_class.call(form:)).to be_failure
    end

    # Pour une modification d'agent, le motif est rangé sur le form de l'élément, que le form rend.
    it "stops a request whose only reason is on an element of the memberships list" do
      agent = create(:agent)
      membership = create(:membership, agent:).tap { create(:data_stream_access, membership: it, data_stream_code: "CERTDC") }
      form = API::Internal::V1::AgentUpdateForm.new(agent:, memberships: [{"id" => membership.id, "role" => "x"}]).tap(&:validate)

      expect(described_class.call(form:)).to be_failure
    end

    it "stops a request refused by a check" do
      form = build(:api_internal_v1_agent_form).tap(&:validate)

      expect(described_class.call(form:, refusals: [:already_attached])).to be_failure
    end

    it "stops a request a check could not conclude" do
      form = build(:api_internal_v1_agent_form).tap(&:validate)

      expect(described_class.call(form:, unavailable: true)).to be_failure
    end
  end
end
