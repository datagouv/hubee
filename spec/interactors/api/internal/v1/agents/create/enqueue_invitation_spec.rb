# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::Agents::Create::EnqueueInvitation do
  include ActiveJob::TestHelper

  describe ".call" do
    let(:agent) { create(:agent) }
    let(:membership) { create(:membership, agent:) }
    let(:api_client) { build_stubbed(:oauth_application, name: "systeme-interne", uid: "uid-123") }
    let(:origin) { {api_client: "systeme-interne", api_client_uid: "uid-123", request_id: "req-42"} }

    def enqueue(send_invitation:, agent_created:, organization_name: "Mairie de Paris")
      form = build(:api_internal_v1_agent_create_form, send_invitation:, siret: "21750056000016", insee_code: "75056")
      form.organization_name = organization_name
      described_class.call(form:, membership:, agent_created:, api_client:, request_id: "req-42")
    end

    it "enqueues the invitation of an agent created by a call that asked for it" do
      result = enqueue(send_invitation: true, agent_created: true)

      expect(result).to be_success
      expect(Hubee::InviteAgentJob).to have_been_enqueued.exactly(:once)
        .with(membership, organization_name: "Mairie de Paris", origin:)
    end

    it "enqueues the invitation without a name when the referential had none" do
      enqueue(send_invitation: true, agent_created: true, organization_name: nil)

      expect(Hubee::InviteAgentJob).to have_been_enqueued.with(membership, organization_name: nil, origin:)
    end

    {
      "an invitation not asked for" => {send_invitation: false, agent_created: true},
      "an agent that already existed" => {send_invitation: true, agent_created: false}
    }.each do |case_name, arguments|
      it "enqueues nothing for #{case_name}" do
        result = enqueue(**arguments)

        expect(result).to be_success
        expect(Hubee::InviteAgentJob).not_to have_been_enqueued
      end
    end

    # Une file qui refuse ne lève pas : `perform_later` rend `false` et garde l'erreur sur le job.
    it "succeeds and reports the failure when the queue refuses the job" do
      expect(Hubee::InviteAgentJob.queue_adapter).to receive(:enqueue).and_raise(ActiveJob::EnqueueError, "queue down")
      expect(Rails.error).to receive(:report).with(
        an_instance_of(ActiveJob::EnqueueError).and(having_attributes(message: "queue down")), handled: true
      )

      expect(enqueue(send_invitation: true, agent_created: true)).to be_success
      expect(Hubee::InviteAgentJob).not_to have_been_enqueued
    end

    # Solid Queue, en production, lève sa propre erreur, que `perform_later` laisse passer.
    it "succeeds and reports the failure when the adapter raises its own error" do
      error = SolidQueue::Job::EnqueueError.new("insert failed")
      expect(Hubee::InviteAgentJob.queue_adapter).to receive(:enqueue).and_raise(error)
      expect(Rails.error).to receive(:report).with(error, handled: true)

      expect(enqueue(send_invitation: true, agent_created: true)).to be_success
    end
  end
end
