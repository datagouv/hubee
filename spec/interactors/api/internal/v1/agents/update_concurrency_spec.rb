# frozen_string_literal: true

require "rails_helper"

# Deux appels qui passent leurs vérifications ensemble, puis écrivent l'un après l'autre. Deux connexions
# doivent voir leurs écritures respectives : pas de transaction de test englobante, donc un nettoyage à la
# main, limité à ce fichier.
RSpec.describe API::Internal::V1::Agents::Update do
  self.use_transactional_tests = false

  let(:api_client) { build_stubbed(:oauth_application, name: "systeme-interne") }

  after do
    [Event, DataStreamAccess, Membership, Agent, OrganizationLink].each(&:delete_all)
  end

  def creation(insee_code)
    {"siret" => "21130055300016", "insee_code" => insee_code, "role" => "member", "data_stream_codes" => ["CERTDC"]}
  end

  # Les deux appels interrogent le référentiel ensemble : aucun n'a encore écrit.
  def meet_at_the_referential(barrier)
    expect(Hubee::HubAPI::Organizations).to receive(:find).twice do
      raise "barrier timed out" unless barrier.wait(5)

      Hubee::Organization.new(name: "Mairie de Marseille")
    end
  end

  # La transaction du premier reste ouverte le temps que le second arrive sur le verrou ou l'index.
  def hold_each_trace
    expect(Event).to receive(:create!).at_least(:once).and_wrap_original do |original, **attributes|
      sleep 0.2
      original.call(**attributes)
    end
  end

  def in_parallel(*calls)
    calls.map { |call|
      Thread.new { ActiveRecord::Base.connection_pool.with_connection { call.call } }
    }.map(&:value)
  end

  def update(agent, payload, request_id)
    agent = Agent.includes(memberships: %i[organization_link data_stream_accesses]).find(agent.id)
    form = API::Internal::V1::AgentUpdateForm.new(agent:, payload:)
    described_class.call(form:, api_client:, request_id:, declared_actor: "admin:42")
  end

  describe ".call" do
    # Le verrou de l'agent fait attendre le second : rejugée ensuite, sa demande voit le rattachement du
    # premier sous le même SIRET.
    it "lets only one of two modifications of an agent attach it under the same SIRET" do
      agent = habilitated_agent
      meet_at_the_referential(Concurrent::CyclicBarrier.new(2))
      stub_subscribed_data_streams("CERTDC", siret: "21130055300016", insee_code: "13055")
      stub_subscribed_data_streams("CERTDC", siret: "21130055300016", insee_code: "13201")
      hold_each_trace

      results = in_parallel(
        -> { update(agent, {"memberships" => [creation("13055")]}, "req-1") },
        -> { update(agent, {"memberships" => [creation("13201")]}, "req-2") }
      )

      expect(results.map(&:success?)).to contain_exactly(true, false)
      refused = results.reject(&:success?).sole
      expect(refused.form.requested_membership_at(0).errors.details).to eq(siret: [{error: :siret_already_attached}])
      expect(Membership.joins(:organization_link).where(agent:, organization_links: {siret: "21130055300016"}).count).to eq(1)
      expect(Event.pluck(:event_type)).to eq(["membership.created"])
    end

    # L'enregistrement prend le même verrou, avant ses validations : l'un des deux voit l'autre.
    it "lets only one of a modification and a registration attach the agent under the same SIRET" do
      agent = habilitated_agent
      meet_at_the_referential(Concurrent::CyclicBarrier.new(2))
      stub_subscribed_data_streams("CERTDC", siret: "21130055300016", insee_code: "13055")
      stub_subscribed_data_streams("CERTDC", siret: "21130055300016", insee_code: "13201")
      hold_each_trace

      results = in_parallel(
        -> { update(agent, {"memberships" => [creation("13055")]}, "req-1") },
        -> {
          form = build(:api_internal_v1_agent_create_form, email: "alice.martin@ville.fr", siret: "21130055300016", insee_code: "13201")
          API::Internal::V1::Agents::Create.call(form:, api_client:, request_id: "req-2")
        }
      )

      expect(results.map(&:success?)).to contain_exactly(true, false)
      expect(Membership.joins(:organization_link).where(agent:, organization_links: {siret: "21130055300016"}).count).to eq(1)
    end

    # Le second INSERT du lien attend la fin du premier puis se heurte à l'index : le lien est relu, et le
    # rattachement s'écrit dans la même transaction.
    it "creates a single link when two agents become an organisation's first ones together" do
      alice = habilitated_agent
      bob = habilitated_agent(email: "bob.durand@ville.fr")
      meet_at_the_referential(Concurrent::CyclicBarrier.new(2))
      stub_subscribed_data_streams("CERTDC", siret: "21130055300016", insee_code: "13055")
      hold_each_trace

      results = in_parallel(
        -> { update(alice, {"memberships" => [creation("13055")]}, "req-1") },
        -> { update(bob, {"memberships" => [creation("13055")]}, "req-2") }
      )

      expect(results.map(&:success?)).to eq([true, true])
      marseille = OrganizationLink.where(siret: "21130055300016").sole
      expect(Membership.where(organization_link: marseille).pluck(:agent_id)).to contain_exactly(alice.id, bob.id)
    end
  end
end
