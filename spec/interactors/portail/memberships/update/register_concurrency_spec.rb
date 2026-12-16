# frozen_string_literal: true

require "rails_helper"

# Deux écritures simultanées : chaque connexion doit voir l'écriture de l'autre, d'où l'absence de transaction
# de test englobante et le nettoyage à la main.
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
          membership.assign_attributes(role: "member", data_stream_codes: ["CERTDC"])
          raise "barrier timed out" unless barrier.wait(5)

          described_class.call(membership:, origin: {request_id: "req", actor_agent_id: actor.agent_id}).success?
        end
      end
    }.map(&:value)

    expect(results).to contain_exactly(true, false)
    expect(Membership.where(organization_link:, role: "local_administrator").count).to eq(1)
  end

  # Le second lit les habilitations avant que le premier les écrive : sans relecture sous verrou, son ajout
  # heurterait l'unicité et finirait en erreur. Un administrateur local qui le reste n'est pas sérialisé par le
  # verrou des administrateurs, un membre l'est.
  {
    "a member" => {role: "member"},
    "a local administrator restricted to some data streams" => {role: "local_administrator"}
  }.each do |target_name, attributes|
    it "lets two simultaneous additions of the same data stream to #{target_name} through, habilitated once" do
      organization_link = create(:organization_link)
      actor = create(:membership, :local_administrator, organization_link:)
      target = create(:membership, organization_link:, data_stream_codes: ["CERTDC"], **attributes)
      barrier = Concurrent::CyclicBarrier.new(2)

      results = Array.new(2) {
        Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            membership = Membership.find(target.id)
            membership.data_stream_codes = ["CERTDC", "AEC"]
            raise "barrier timed out" unless barrier.wait(5)

            described_class.call(membership:, origin: {request_id: "req", actor_agent_id: actor.agent_id}).success?
          end
        end
      }.map(&:value)

      expect(results).to eq([true, true])
      expect(DataStreamAccess.where(membership: target).pluck(:data_stream_code)).to contain_exactly("AEC", "CERTDC")
    end
  end

  describe "alongside the internal API" do
    let(:api_client) { build_stubbed(:oauth_application, name: "admin-portal") }

    # Le premier à écrire garde sa transaction ouverte, verrous pris, jusqu'à ce que l'autre les attende.
    def hold_the_first_trace(writing)
      expect(Event).to receive(:create!).at_least(:once).and_wrap_original do |original, **attributes|
        if Thread.current[:first_writer]
          writing.set
          wait_until_another_connection_waits_on_my_locks
        end
        original.call(**attributes)
      end
    end

    # pg_stat_activity est figé pour la durée de la transaction : l'instantané est vidé à chaque tour.
    def wait_until_another_connection_waits_on_my_locks
      500.times do
        Event.connection.execute("SELECT pg_stat_clear_snapshot()")
        return if Event.connection.select_value(<<~SQL).positive?
          SELECT count(*) FROM pg_stat_activity WHERE pg_backend_pid() = ANY(pg_blocking_pids(pid))
        SQL

        sleep 0.01
      end
      raise "no connection waits on my locks"
    end

    # Chacun lit l'agent avant que l'autre écrive.
    def portal_write(target, actor, data_stream_codes)
      membership = Membership.find(target.id)
      membership.data_stream_codes = data_stream_codes
      -> { described_class.call(membership:, origin: {request_id: "req-portail", actor_agent_id: actor.agent_id}) }
    end

    def api_write(target, data_stream_codes)
      form = agent_update_form(Agent.find(target.agent_id),
        {"memberships" => [{"id" => target.id, "data_stream_codes" => data_stream_codes}]})
      -> { API::Internal::V1::Agents::Update.call(form:, api_client:, request_id: "req-api", declared_actor: "admin:42") }
    end

    {"req-portail" => %i[portal api], "req-api" => %i[api portal]}.each do |first_request_id, order|
      it "adds once a data stream both add, #{order.first} first, only the first one tracing the addition" do
        target = habilitated_agent.memberships.sole
        actor = create(:membership, :local_administrator, organization_link: target.organization_link)
        stub_subscribed_data_streams("CERTDC", "DECES")
        writes = {portal: portal_write(target, actor, ["CERTDC", "DECES"]), api: api_write(target, ["CERTDC", "DECES"])}
        writing = Concurrent::Event.new
        hold_the_first_trace(writing)

        results = order.map.with_index { |writer, position|
          Thread.new do
            ActiveRecord::Base.connection_pool.with_connection do
              Thread.current[:first_writer] = position.zero?
              raise "first writer never wrote" unless position.zero? || writing.wait(5)

              writes.fetch(writer).call.success?
            end
          end
        }.map(&:value)

        expect(results).to eq([true, true])
        expect(DataStreamAccess.where(membership: target).pluck(:data_stream_code)).to contain_exactly("CERTDC", "DECES")
        expect(Event.where(event_type: "membership.updated").sole.metadata).to include("request_id" => first_request_id,
          "before" => {"data_stream_codes" => ["CERTDC"]}, "after" => {"data_stream_codes" => ["CERTDC", "DECES"]})
      end
    end
  end
end
