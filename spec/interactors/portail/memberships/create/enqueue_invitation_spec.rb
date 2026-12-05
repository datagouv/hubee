# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Memberships::Create::EnqueueInvitation do
  include ActiveJob::TestHelper

  describe ".call" do
    let(:membership) { create(:membership, data_stream_codes: ["CERTDC"]) }
    let(:origin) { {request_id: "req-1", actor_agent_id: "a-1", actor_email: "admin@ville.fr"} }

    it "enqueues the invitation with the name of the organisation and the origin" do
      result = described_class.call(membership:, organization_name: "Mairie de Paris", origin:)

      expect(result).to be_success
      expect(Hubee::InviteAgentJob).to have_been_enqueued.exactly(:once)
        .with(membership, organization_name: "Mairie de Paris", origin:)
    end

    it "enqueues the invitation without a name when the referential had none" do
      described_class.call(membership:, organization_name: nil, origin:)

      expect(Hubee::InviteAgentJob).to have_been_enqueued.exactly(:once).with(membership, organization_name: nil, origin:)
    end

    # Une file qui refuse ne lève pas : `perform_later` rend `false` et garde l'erreur sur le job. Le refus
    # passe donc par l'adaptateur, comme en production.
    it "succeeds and reports the failure when the queue refuses the job" do
      expect(Hubee::InviteAgentJob.queue_adapter).to receive(:enqueue).and_raise(ActiveJob::EnqueueError, "queue down")
      expect(Rails.error).to receive(:report).with(
        an_instance_of(ActiveJob::EnqueueError).and(having_attributes(message: "queue down")),
        handled: true, context: {membership_id: membership.id}
      )

      expect(described_class.call(membership:, organization_name: "Mairie de Paris", origin:)).to be_success
      expect(Hubee::InviteAgentJob).not_to have_been_enqueued
    end

    # Solid Queue, en production, lève sa propre erreur (qui n'est pas celle d'Active Job) : `perform_later`
    # la laisse passer, et l'ajout déjà enregistré ne doit pas en devenir une 500.
    it "succeeds and reports the failure when the adapter raises its own error" do
      error = SolidQueue::Job::EnqueueError.new("insert failed")
      expect(Hubee::InviteAgentJob.queue_adapter).to receive(:enqueue).and_raise(error)
      expect(Rails.error).to receive(:report).with(error, handled: true, context: {membership_id: membership.id})

      expect(described_class.call(membership:, organization_name: "Mairie de Paris", origin:)).to be_success
      expect(Hubee::InviteAgentJob).not_to have_been_enqueued
    end
  end
end
