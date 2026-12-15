# frozen_string_literal: true

require "rails_helper"

# Deux administrateurs locaux qui se rétrogradent l'un l'autre au même instant : chaque connexion doit voir
# l'écriture de l'autre, d'où l'absence de transaction de test englobante et le nettoyage à la main.
RSpec.describe Portail::Memberships::Update::Register do
  self.use_transactional_tests = false

  after do
    [Event, DataStreamAccess, Membership, Agent, OrganizationLink].each(&:delete_all)
  end

  it "lets only one of two crossed demotions through, the organisation keeping a local administrator" do
    organization_link = create(:organization_link)
    first, second = Array.new(2) { create(:membership, :local_administrator, organization_link:) }
    barrier = Concurrent::CyclicBarrier.new(2)

    results = [[first, second], [second, first]].map { |actor, target|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          membership = Membership.find(target.id)
          before = Portail::Memberships::Update.traced_state(membership)
          membership.assign_attributes(role: "member", data_stream_codes: ["CERTDC"])
          raise "barrier timed out" unless barrier.wait(5)

          described_class.call(membership:, before:, origin: {request_id: "req", actor_agent_id: actor.agent_id}).success?
        end
      end
    }.map(&:value)

    expect(results).to contain_exactly(true, false)
    expect(Membership.where(organization_link:, role: "local_administrator").count).to eq(1)
  end
end
