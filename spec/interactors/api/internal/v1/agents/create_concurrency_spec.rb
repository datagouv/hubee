# frozen_string_literal: true

require "rails_helper"

# L'import enregistre en parallèle, et les premiers agents d'une organisation arrivent ensemble.
# Deux connexions doivent voir leurs écritures respectives : pas de transaction de test englobante,
# donc un nettoyage à la main, limité à ce fichier.
RSpec.describe API::Internal::V1::Agents::Create do
  self.use_transactional_tests = false

  let(:api_client) { build_stubbed(:oauth_application, name: "systeme-interne") }

  after do
    [Event, DataStreamAccess, Membership, Agent, OrganizationLink].each(&:delete_all)
  end

  # Le rattachement que construit l'organizer : agir au moment où il s'enregistre.
  def on_membership_save(times: 1, &on_save)
    expect(Membership).to receive(:new).exactly(times).times.and_wrap_original do |original, **attributes|
      original.call(**attributes).tap { expect(it).to receive(:save!).and_wrap_original(&on_save) }
    end
  end

  # Une insertion d'une autre connexion, qui abandonne si le verrou de l'agent ne se libère pas.
  def insert_membership_elsewhere(agent, organization_link)
    Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do |connection|
        connection.transaction do
          connection.execute("SET LOCAL lock_timeout = '1s'")
          Membership.insert({agent_id: agent.id, organization_link_id: organization_link.id})
        end
        nil
      rescue ActiveRecord::LockWaitTimeout => e
        e.class
      end
    end
  end

  # Deux premiers agents d'une organisation enregistrés ensemble créent chacun le lien, dans la
  # transaction de Register. Une autre connexion a inséré le lien sans encore commiter : la recherche ne
  # le voit pas, l'INSERT attend sa fin puis se heurte à l'index, et le lien est relu. L'INSERT refusé ne
  # doit pas rendre la transaction inutilisable : le rattachement et ses traces s'écrivent ensuite.
  describe API::Internal::V1::Agents::Create::Register do
    def insert_link_elsewhere
      inserted = Queue.new
      thread = Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do |connection|
          connection.transaction do
            OrganizationLink.insert({siret: "21750056000016", insee_code: "75056"})
            inserted << true
            sleep 0.3
          end
        end
      end
      inserted.pop
      thread
    end

    def failed_queries_during
      failed_queries = Queue.new
      on_failed_query = ->(*, payload) { failed_queries << payload[:exception_object].class if payload[:exception_object] }
      ActiveSupport::Notifications.subscribed(on_failed_query, "sql.active_record") { yield }
      Array.new(failed_queries.size) { failed_queries.pop }
    end

    it "reads the link another registration inserted meanwhile, stopped by the unique index, and goes on" do
      elsewhere = insert_link_elsewhere
      result = nil

      failed_queries = failed_queries_during do
        result = described_class.call(form: build(:api_internal_v1_agent_create_form), api_client:, request_id: "req-1")
      end
      elsewhere.join

      expect(failed_queries).to eq([ActiveRecord::RecordNotUnique])
      expect(result).to be_success
      expect(result.membership.reload.organization_link).to eq(OrganizationLink.sole)
      expect(Event.pluck(:event_type)).to contain_exactly("agent.created", "membership.created")
    end
  end

  describe ".call" do
    # Tout rejeu est refusé comme déjà rattaché, même quand l'appel rejoué part en même temps.
    it "refuses as already attached the same registration sent twice at the same time" do
      agent = create(:agent, email: "alice.martin@ville.fr")
      create(:organization_link, siret: "21750056000016", insee_code: "75056")
      # Les deux appels passent leurs vérifications ensemble sans voir de rattachement. Le verrou sur
      # l'agent fait attendre le second jusqu'à la fin de la transaction du premier : la validation
      # d'unicité voit alors le rattachement.
      barrier = Concurrent::CyclicBarrier.new(2)
      stub_subscribed_data_streams("CERTDC")
      expect(Hubee::HubAPI::Organizations).to receive(:find).twice do
        raise "barrier timed out" unless barrier.wait(5)
        Hubee::Organization.new(name: "Mairie de Paris")
      end
      expect(Event).to receive(:create!).once.and_wrap_original do |original, **attributes|
        sleep 0.2
        original.call(**attributes)
      end

      results = %w[req-1 req-2].map { |request_id|
        Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            form = build(:api_internal_v1_agent_create_form, email: "alice.martin@ville.fr")
            described_class.call(form:, api_client:, request_id:)
          end
        end
      }.map(&:value)

      expect(results.map(&:success?)).to contain_exactly(true, false)
      expect(results.reject(&:success?).sole.refusals).to eq([:already_attached])
      expect(Membership.pluck(:agent_id)).to eq([agent.id])
      expect(Event.pluck(:event_type)).to eq(["membership.created"])
    end

    # Même une insertion hors de ce code attend le verrou : la clé étrangère vers l'agent l'exige.
    # L'index n'est donc atteint que sans verrou (exemple suivant).
    it "makes an attachment written outside this code wait for the lock" do
      agent = create(:agent, email: "alice.martin@ville.fr")
      organization_link = create(:organization_link, siret: "21750056000016", insee_code: "75056")
      stub_subscribed_data_streams("CERTDC")
      expect(Hubee::HubAPI::Organizations).to receive(:find).and_return(Hubee::Organization.new(name: "Mairie de Paris"))
      outside = nil
      # Entre le verrou, pris avant les validations, et l'INSERT du rattachement : seul le verrou peut
      # retenir l'insertion. Elle ne peut l'obtenir : l'attendre, c'est attendre son abandon. La validation du
      # form, hors transaction, ne retient rien : l'insertion se tente à celle de l'enregistrement.
      expect(Membership).to receive(:new).and_wrap_original do |original, **attributes|
        original.call(**attributes).tap do |membership|
          expect(membership).to receive(:one_membership_per_siret).twice.and_wrap_original do |validation|
            if Membership.connection.transaction_open?
              outside = insert_membership_elsewhere(agent, organization_link)
              outside.join
            end
            validation.call
          end
        end
      end

      result = described_class.call(form: build(:api_internal_v1_agent_create_form, email: "alice.martin@ville.fr"),
        api_client:, request_id: "req-1")

      expect(outside.value).to eq(ActiveRecord::LockWaitTimeout)
      expect(result).to be_success
      expect(Membership.where(agent:).count).to eq(1)
    end

    # Sans verrou, la validation du second ne voit pas le rattachement non commité du premier :
    # l'index l'arrête, le rescue le traduit.
    it "still refuses as already attached through the unique index once the lock is gone" do
      agent = create(:agent, email: "alice.martin@ville.fr")
      create(:organization_link, siret: "21750056000016", insee_code: "75056")
      # Le verrou ôté : la relecture de l'agent se fait sans FOR UPDATE. Deux par appel : à la validation du
      # form, hors transaction, puis à l'enregistrement.
      expect(Agent).to receive(:lock).exactly(4).times.and_return(Agent.all)
      barrier = Concurrent::CyclicBarrier.new(2)
      stub_subscribed_data_streams("CERTDC")
      expect(Hubee::HubAPI::Organizations).to receive(:find).twice do
        raise "barrier timed out" unless barrier.wait(5)
        Hubee::Organization.new(name: "Mairie de Paris")
      end
      raised = Queue.new
      on_membership_save(times: 2) do |original|
        original.call
      rescue => e
        raised << e.class
        raise
      end
      expect(Event).to receive(:create!).once.and_wrap_original do |original, **attributes|
        sleep 0.2
        original.call(**attributes)
      end

      results = %w[req-1 req-2].map { |request_id|
        Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            form = build(:api_internal_v1_agent_create_form, email: "alice.martin@ville.fr")
            described_class.call(form:, api_client:, request_id:)
          end
        end
      }.map(&:value)

      expect(results.map(&:success?)).to contain_exactly(true, false)
      expect(results.reject(&:success?).sole.refusals).to eq([:already_attached])
      expect(Array.new(raised.size) { raised.pop }).to eq([ActiveRecord::RecordNotUnique])
      expect(Membership.where(agent:).count).to eq(1)
      expect(Event.pluck(:event_type)).to eq(["membership.created"])
    end

    # Deux ajouts simultanés du même nouvel agent, dans deux organisations : le second se heurte à
    # l'index unique de l'adresse, relit l'agent du premier et le rattache. L'INSERT refusé ne doit pas
    # rendre inutilisable la transaction du second.
    it "registers the same new agent twice at the same time in two organisations, under a single agent" do
      barrier = Concurrent::CyclicBarrier.new(2)
      stub_subscribed_data_streams("CERTDC")
      stub_subscribed_data_streams("CERTDC", siret: "13002526500013")
      expect(Hubee::HubAPI::Organizations).to receive(:find).twice do
        raise "barrier timed out" unless barrier.wait(5)
        Hubee::Organization.new(name: "Mairie de Paris")
      end
      expect(Event).to receive(:create!).exactly(3).times.and_wrap_original do |original, **attributes|
        sleep 0.2
        original.call(**attributes)
      end
      failed_queries = Queue.new
      on_failed_query = ->(*, payload) { failed_queries << payload[:exception_object].class if payload[:exception_object] }

      results = ActiveSupport::Notifications.subscribed(on_failed_query, "sql.active_record") do
        %w[21750056000016 13002526500013].map { |siret|
          Thread.new do
            ActiveRecord::Base.connection_pool.with_connection do
              form = build(:api_internal_v1_agent_create_form, email: "alice.martin@ville.fr", siret:)
              described_class.call(form:, api_client:, request_id: siret)
            end
          end
        }.map(&:value)
      end

      expect(results).to all(be_success)
      expect(results.map(&:agent_created)).to contain_exactly(true, false)
      expect(Array.new(failed_queries.size) { failed_queries.pop }).to eq([ActiveRecord::RecordNotUnique])
      agent = Agent.sole
      expect(agent.email).to eq("alice.martin@ville.fr")
      expect(agent.organization_links.pluck(:siret)).to contain_exactly("21750056000016", "13002526500013")
      expect(Event.pluck(:event_type)).to contain_exactly("agent.created", "membership.created", "membership.created")
    end

    # Un seul rattachement par SIRET, même pour deux appels qui partent ensemble sous deux codes
    # guichet. Aucun index ne tient cet invariant, qui traverse une jointure.
    it "refuses as attached to the SIRET the same agent registered at the same time under another insee code" do
      agent = create(:agent, email: "alice.martin@ville.fr")
      # Les deux appels se retrouvent après leurs vérifications, et le premier garde sa transaction
      # ouverte sur sa trace : sans verrou, la validation du second ne verrait pas le rattachement.
      barrier = Concurrent::CyclicBarrier.new(2)
      stub_subscribed_data_streams("CERTDC")
      stub_subscribed_data_streams("CERTDC", insee_code: "75101")
      expect(Hubee::HubAPI::Organizations).to receive(:find).twice do
        raise "barrier timed out" unless barrier.wait(5)
        Hubee::Organization.new(name: "Mairie de Paris")
      end
      expect(Event).to receive(:create!).once.and_wrap_original do |original, **attributes|
        sleep 0.2
        original.call(**attributes)
      end

      results = %w[75056 75101].map { |insee_code|
        Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            form = build(:api_internal_v1_agent_create_form, email: "alice.martin@ville.fr", insee_code:)
            described_class.call(form:, api_client:, request_id: insee_code)
          end
        end
      }.map(&:value)

      expect(results.map(&:success?)).to contain_exactly(true, false)
      expect(results.reject(&:success?).sole.refusals).to eq([:siret_already_attached])
      expect(Membership.pluck(:agent_id)).to eq([agent.id])
    end
  end
end
