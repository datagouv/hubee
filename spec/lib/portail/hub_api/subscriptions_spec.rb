# frozen_string_literal: true

require "rails_helper"

# La frontière avec la gem pour les abonnements d'une organisation.
RSpec.describe Portail::HubAPI::Subscriptions do
  let(:siret) { HubApiV1::Testing::Factories::DEFAULT_SIRET }
  let(:insee_code) { HubApiV1::Testing::Factories::DEFAULT_CODE_INSEE }

  describe ".list" do
    # Deux abonnements aux valeurs distinctes : une traduction qui recopierait le premier
    # passerait un test à un seul abonnement. Le mode d'accès arrive en Symbol et ressort en
    # String, comme l'état d'un télédossier.
    it "translates the upstream subscriptions into portal models" do
      client = HubApiV1::Testing::FakeClient.new
      client.add_subscription(build_v2_subscription(access_mode: :portal,
        data_stream_code: "CERTDC", data_stream_name: "Certificat de décès électronique"))
      client.add_subscription(build_v2_subscription(id: "sub-2", access_mode: :api, read_package: false,
        data_stream_code: "AEC", data_stream_name: "Actes d'état civil"))

      list = described_class.list(siret: siret, insee_code: insee_code, client: client)

      expect(list).to be_a(Portail::Subscription::List)
      expect(list.subscriptions).to all(be_a(Portail::Subscription))
      expect(list.subscriptions.map { |subscription| subscription.data_stream_code }).to contain_exactly("CERTDC", "AEC")
      expect(list.subscriptions.find { |subscription| subscription.data_stream_code == "CERTDC" }).to have_attributes(
        id: "550e8400-e29b-41d4-a716-446655440000", data_stream_name: "Certificat de décès électronique",
        read_package: true, create_package: false, access_mode: "portal"
      )
      expect(list.subscriptions.find { |subscription| subscription.data_stream_code == "AEC" })
        .to have_attributes(data_stream_name: "Actes d'état civil", read_package: false, access_mode: "api")
    end

    # L'organisation servie voyage avec l'abonnement : la policy la confronte au rattachement.
    it "carries the organisation the upstream served" do
      client = HubApiV1::Testing::FakeClient.new
      client.add_subscription(build_v2_subscription)

      list = described_class.list(siret: siret, insee_code: insee_code, client: client)

      expect(list.subscriptions.first.subscriber)
        .to eq(Portail::Organization.new(siret: siret, insee_code: insee_code))
    end

    # Un flux que l'amont ne nomme pas reste un abonnement entier : l'intitulé seul manque.
    it "leaves an unnamed data stream unnamed" do
      client = HubApiV1::Testing::FakeClient.new
      client.add_subscription(build_v2_subscription(data_stream_code: "CERTDC", data_stream_name: nil))

      list = described_class.list(siret: siret, insee_code: insee_code, client: client)

      expect(list.subscriptions.first).to have_attributes(data_stream_name: nil, read_package: true)
    end

    # Un canal non renseigné en amont reste inconnu ici : « » ferait croire à une valeur.
    it "leaves an unset access mode unknown" do
      client = HubApiV1::Testing::FakeClient.new
      client.add_subscription(build_v2_subscription(access_mode: nil))

      list = described_class.list(siret: siret, insee_code: insee_code, client: client)

      expect(list.subscriptions.first).to have_attributes(read_package: true, access_mode: nil)
      expect(list.subscriptions.first).not_to be_readable_via_portal
    end

    # Une activation planifiée ne lit pas encore : seule sa date la distingue d'un abonnement inactif.
    it "carries the date a scheduled activation takes effect" do
      starts_at = 1.week.from_now.beginning_of_day
      client = HubApiV1::Testing::FakeClient.new
      client.add_subscription(build_v2_subscription(read_package: false, read_package_from: starts_at))

      list = described_class.list(siret: siret, insee_code: insee_code, client: client)

      expect(list.subscriptions.first).to have_attributes(read_package: false, read_package_from: starts_at)
      expect(list.subscriptions.first).to be_scheduled_activation
    end

    # Hash complet : la lecture doit rester bornée sur le couple, pas sur le seul SIRET.
    it "sends the portal vocabulary as the upstream keywords" do
      client = HubApiV1::Testing::FakeClient.new
      expect(HubApiV1::V2::Subscription).to receive(:list)
        .with(siret: siret, code_insee: insee_code, client: client).and_return([])

      described_class.list(siret: siret, insee_code: insee_code, client: client)
    end

    it "hands the gem its shared client when none is injected" do
      shared = use_hub_api_fake_client
      expect(HubApiV1::V2::Subscription).to receive(:list)
        .with(siret: siret, code_insee: insee_code, client: shared).and_return([])

      described_class.list(siret: siret, insee_code: insee_code)
    end

    # Même politique que les télédossiers : une panne est un incident signalé, un refus non.
    it "raises Unavailable, reported, on a transport failure" do
      use_hub_api_fake_client
      expect(HubApiV1::V2::Subscription).to receive(:list).and_raise(HubApiV1::Client::ServerError)
      expect(Rails.error).to receive(:report).with(instance_of(HubApiV1::Client::ServerError), handled: true)

      expect {
        described_class.list(siret: siret, insee_code: insee_code)
      }.to raise_error(Portail::HubAPI::Unavailable)
    end

    it "raises InvalidRequest, not reported, on an argument the upstream refuses" do
      use_hub_api_fake_client
      expect(HubApiV1::V2::Subscription).to receive(:list).and_raise(HubApiV1::V2::InvalidArgumentError)
      expect(Rails.error).not_to receive(:report)

      expect {
        described_class.list(siret: siret, insee_code: insee_code)
      }.to raise_error(Portail::HubAPI::InvalidRequest)
    end
  end

  describe ".find" do
    let(:id) { "550e8400-e29b-41d4-a716-446655440000" }

    # Des valeurs distinctes des défauts sur chaque axe : une traduction qui ignorerait l'un d'eux
    # retomberait sur le défaut et passerait. La fréquence arrive en Symbol et ressort en String.
    it "translates the upstream subscription detail into portal models" do
      client = HubApiV1::Testing::FakeClient.new
      client.add_subscription(build_v2_subscription_detail(
        subscription: build_v2_subscription(access_mode: :api),
        delivery_email_configuration: build_v2_delivery_email_configuration(
          frequency: :twice_daily, recipients: ["a@commune.fr", "b@commune.fr"]
        ),
        delegation: build_v2_delegation
      ))

      subscription_detail = described_class.find(id: id, siret: siret, insee_code: insee_code, client: client)

      expect(subscription_detail).to be_a(Portail::Subscription::Detail)
      expect(subscription_detail.subscription).to be_a(Portail::Subscription)
      expect(subscription_detail.subscription).to have_attributes(id: id, access_mode: "api",
        data_stream_code: "CERTDC", subscriber: Portail::Organization.new(siret: siret, insee_code: insee_code))
      expect(subscription_detail.delivery_email_configuration).to eq(
        Portail::Subscription::DeliveryEmailConfiguration.new(
          frequency: "twice_daily", recipients: ["a@commune.fr", "b@commune.fr"]
        )
      )
      expect(subscription_detail.delegation).to eq(Portail::Subscription::Delegation.new(
        editor_siret: "13002526500013", editor_insee_code: "75056", editor_name: "Solution interne"
      ))
    end

    it "leaves no delegation on a portal subscription" do
      client = HubApiV1::Testing::FakeClient.new
      client.add_subscription(build_v2_subscription_detail)

      subscription_detail = described_class.find(id: id, siret: siret, insee_code: insee_code, client: client)

      expect(subscription_detail.subscription).to have_attributes(access_mode: "portal")
      expect(subscription_detail.delegation).to be_nil
    end

    # Le référentiel des organisations n'a pas nommé l'éditeur : la gem rend le détail quand même,
    # l'éditeur reste identifié par son couple.
    it "keeps an editor the upstream could not name" do
      client = HubApiV1::Testing::FakeClient.new
      client.add_subscription(build_v2_subscription_detail(
        subscription: build_v2_subscription(access_mode: :api), delegation: build_v2_delegation(editor_name: nil)
      ))

      subscription_detail = described_class.find(id: id, siret: siret, insee_code: insee_code, client: client)

      expect(subscription_detail.delegation).to have_attributes(editor_siret: "13002526500013",
        editor_insee_code: "75056", editor_name: nil)
    end

    # Inexistant ou hors périmètre, confondus par la gem : un refus, pas un incident. Le refus réel
    # du FakeClient, pas un bouchon de la gem.
    it "raises NotFound, not reported, on an unknown subscription" do
      client = HubApiV1::Testing::FakeClient.new
      expect(Rails.error).not_to receive(:report)

      expect {
        described_class.find(id: id, siret: siret, insee_code: insee_code, client: client)
      }.to raise_error(Portail::HubAPI::NotFound)
    end

    # Même SIRET, autre code INSEE : la lecture est bornée sur le couple, pas sur le seul SIRET, que
    # deux organisations peuvent partager.
    it "raises NotFound on a subscription of another organisation sharing the SIRET" do
      client = HubApiV1::Testing::FakeClient.new
      client.add_subscription(build_v2_subscription_detail(
        subscription: build_v2_subscription(organization: build_v2_recipient(siret: siret, code_insee: "75056"))
      ))

      expect {
        described_class.find(id: id, siret: siret, insee_code: insee_code, client: client)
      }.to raise_error(Portail::HubAPI::NotFound)
    end

    it "raises InvalidRequest, not reported, on a malformed id" do
      use_hub_api_fake_client
      expect(Rails.error).not_to receive(:report)

      expect {
        described_class.find(id: "pas-un-uuid", siret: siret, insee_code: insee_code)
      }.to raise_error(Portail::HubAPI::InvalidRequest)
    end

    it "raises Unavailable, reported, on a transport failure" do
      use_hub_api_fake_client
      expect(HubApiV1::V2::Subscription).to receive(:find).and_raise(HubApiV1::Client::ServerError)
      expect(Rails.error).to receive(:report).with(instance_of(HubApiV1::Client::ServerError), handled: true)

      expect {
        described_class.find(id: id, siret: siret, insee_code: insee_code)
      }.to raise_error(Portail::HubAPI::Unavailable)
    end
  end

  describe ".credentials" do
    let(:id) { "550e8400-e29b-41d4-a716-446655440000" }
    let(:client) { HubApiV1::Testing::FakeClient.new }
    # Tiré au hasard : aucune chaîne qui ressemble à un secret dans le dépôt (GitGuardian), et une
    # spec de non-fuite qui ne peut pas passer sur une valeur connue.
    let(:secret_value) { SecureRandom.hex(16) }

    def add_api_subscription(**)
      client.add_subscription(build_v2_subscription_detail(subscription: build_v2_subscription(access_mode: :api, **)))
    end

    it "translates the upstream credentials, the secret still wrapped" do
      add_api_subscription
      client.add_subscription_credentials(subscription_id: id, credentials: build_v2_subscription_credentials(
        client_id: "SI-22770001000019-77372-CERTDC", client_secret: HubApiV1::Secret.new(secret_value)
      ))

      credentials = described_class.credentials(id: id, siret: siret, insee_code: insee_code, client: client)

      expect(credentials).to be_a(Portail::Subscription::Credentials)
      expect(credentials.client_id).to eq("SI-22770001000019-77372-CERTDC")
      expect(credentials.client_secret).to eq(HubApiV1::Secret.new(secret_value))
    end

    it "keeps the secret out of the log" do
      add_api_subscription
      client.add_subscription_credentials(subscription_id: id,
        credentials: build_v2_subscription_credentials(client_secret: HubApiV1::Secret.new(secret_value)))

      events = capture_semantic_logger_events do
        described_class.credentials(id: id, siret: siret, insee_code: insee_code, client: client)
      end

      expect(events.map { |event| [event.message, event.payload].inspect }.join).not_to include(secret_value)
    end

    # Client absent ou ambigu, abonnement inactif : un cas support durable, pas un incident.
    it "raises CredentialsRefused, not reported, when the upstream refuses to serve them" do
      add_api_subscription
      expect(Rails.error).not_to receive(:report)

      expect {
        described_class.credentials(id: id, siret: siret, insee_code: insee_code, client: client)
      }.to raise_error(Portail::HubAPI::CredentialsRefused)
    end

    it "raises NotFound, not reported, on a subscription of another organisation" do
      add_api_subscription(organization: build_v2_recipient(siret: siret, code_insee: "75056"))
      expect(Rails.error).not_to receive(:report)

      expect {
        described_class.credentials(id: id, siret: siret, insee_code: insee_code, client: client)
      }.to raise_error(Portail::HubAPI::NotFound)
    end

    it "raises InvalidRequest, not reported, on a malformed id" do
      expect(Rails.error).not_to receive(:report)

      expect {
        described_class.credentials(id: "pas-un-uuid", siret: siret, insee_code: insee_code, client: client)
      }.to raise_error(Portail::HubAPI::InvalidRequest)
    end

    it "raises Unavailable, reported, on a transport failure" do
      use_hub_api_fake_client
      expect(HubApiV1::V2::Subscription).to receive(:credentials).and_raise(HubApiV1::Client::ServerError)
      expect(Rails.error).to receive(:report).with(instance_of(HubApiV1::Client::ServerError), handled: true)

      expect {
        described_class.credentials(id: id, siret: siret, insee_code: insee_code)
      }.to raise_error(Portail::HubAPI::Unavailable)
    end
  end

  describe ".update" do
    let(:id) { "550e8400-e29b-41d4-a716-446655440000" }

    # Le FakeClient rejoue le PATCH de hub-api : l'abonnement inactif sans canal s'active en
    # portail, et le détail rendu est celui qu'il a enregistré. Le portail parle en String, la gem
    # en Symbol.
    it "sends the settings in the gem's words and returns the subscription detail" do
      client = HubApiV1::Testing::FakeClient.new
      client.add_subscription(build_v2_subscription(read_package: false, access_mode: nil))
      expect(HubApiV1::V2::Subscription).to receive(:update).with(id: id, siret: siret, code_insee: insee_code,
        client: client, read_package: true, read_package_from: nil, access_mode: :portal).and_call_original

      subscription_detail = described_class.update(id: id, siret: siret, insee_code: insee_code, client: client,
        read_package: true, read_package_from: nil, access_mode: "portal")

      expect(subscription_detail).to be_a(Portail::Subscription::Detail)
      expect(subscription_detail.subscription).to have_attributes(id: id, read_package: true, access_mode: "portal")
    end

    # La fréquence, String dans le portail, repart en Symbol ; hub-api rend les adresses en minuscules.
    it "sends the delivery emails in the gem's words" do
      client = HubApiV1::Testing::FakeClient.new
      client.add_subscription(build_v2_subscription)
      expect(HubApiV1::V2::Subscription).to receive(:update).with(id: id, siret: siret, code_insee: insee_code,
        client: client, delivery_email_configuration: HubApiV1::V2::DeliveryEmailConfiguration.new(
          frequency: :daily, recipients: ["A@commune.fr", "b@commune.fr"]
        )).and_call_original

      subscription_detail = described_class.update(id: id, siret: siret, insee_code: insee_code, client: client,
        delivery_email_configuration: Portail::Subscription::DeliveryEmailConfiguration.new(
          frequency: "daily", recipients: ["A@commune.fr", "b@commune.fr"]
        ))

      expect(subscription_detail.delivery_email_configuration).to eq(
        Portail::Subscription::DeliveryEmailConfiguration.new(
          frequency: "daily", recipients: ["a@commune.fr", "b@commune.fr"]
        )
      )
    end

    # Le nom se lit au référentiel : l'écriture ne porte que le couple.
    it "designates the editor in the gem's words, named by the referential on the way back" do
      client = HubApiV1::Testing::FakeClient.new
      client.add_organization(build_organization_record(type: "EDT", siret: "35142130000036", branch_code: "44109",
        name: "ARPÈGE"))
      client.add_subscription(build_v2_subscription(access_mode: :api))
      expect(HubApiV1::V2::Subscription).to receive(:update).with(id: id, siret: siret, code_insee: insee_code,
        client: client, delegation: HubApiV1::V2::Delegation.new(
          editor_siret: "35142130000036", editor_code_insee: "44109", editor_name: nil
        )).and_call_original

      subscription_detail = described_class.update(id: id, siret: siret, insee_code: insee_code, client: client,
        delegation: Portail::Subscription::Delegation.new(
          editor_siret: "35142130000036", editor_insee_code: "44109", editor_name: "Arpège"
        ))

      expect(subscription_detail.delegation).to eq(Portail::Subscription::Delegation.new(
        editor_siret: "35142130000036", editor_insee_code: "44109", editor_name: "ARPÈGE"
      ))
    end

    it "raises SubscriptionUpdateRefused, not reported, on an editor the referential does not know" do
      client = HubApiV1::Testing::FakeClient.new
      client.add_subscription(build_v2_subscription(access_mode: :api))
      expect(Rails.error).not_to receive(:report)

      expect {
        described_class.update(id: id, siret: siret, insee_code: insee_code, client: client,
          delegation: Portail::Subscription::Delegation.new(editor_siret: "35142130000036", editor_insee_code: "44109",
            editor_name: nil))
      }.to raise_error(Portail::HubAPI::SubscriptionUpdateRefused) { expect(it.reason).to eq(:editor_not_found) }
    end

    # Le refus réel du FakeClient : un autre abonnement de la structure lit déjà ce flux.
    it "raises SubscriptionUpdateRefused, not reported, with the reason the gem gave" do
      client = HubApiV1::Testing::FakeClient.new
      client.add_subscription(build_v2_subscription(read_package: false))
      client.add_subscription(build_v2_subscription(id: "650e8400-e29b-41d4-a716-446655440000"))
      expect(Rails.error).not_to receive(:report)

      expect {
        described_class.update(id: id, siret: siret, insee_code: insee_code, client: client,
          read_package: true, read_package_from: nil)
      }.to raise_error(Portail::HubAPI::SubscriptionUpdateRefused) { |error|
        expect(error.reason).to eq(:another_active_subscription)
      }
    end

    # Un refus que la gem ne reconnaît pas reste un refus : rien n'a été modifié.
    it "raises SubscriptionUpdateRefused, not reported, on a refusal the gem could not name" do
      use_hub_api_fake_client
      stub_hub_api_v2_subscription_update_refused(id, siret: siret, code_insee: insee_code, reason: :unknown)
      expect(Rails.error).not_to receive(:report)

      expect {
        described_class.update(id: id, siret: siret, insee_code: insee_code, access_mode: "api")
      }.to raise_error(Portail::HubAPI::SubscriptionUpdateRefused) { |error| expect(error.reason).to eq(:unknown) }
    end

    it "raises NotFound on a subscription of another organisation sharing the SIRET" do
      client = HubApiV1::Testing::FakeClient.new
      client.add_subscription(build_v2_subscription(organization: build_v2_recipient(siret: siret, code_insee: "75056")))

      expect {
        described_class.update(id: id, siret: siret, insee_code: insee_code, client: client, access_mode: "api")
      }.to raise_error(Portail::HubAPI::NotFound)
    end

    # Minuit passé entre la saisie et l'envoi : la gem refuse avant l'appel, avec son motif.
    it "raises SubscriptionUpdateRefused, not reported, on an activation date no longer in the future" do
      client = HubApiV1::Testing::FakeClient.new
      client.add_subscription(build_v2_subscription(read_package: false))
      expect(Rails.error).not_to receive(:report)

      expect {
        described_class.update(id: id, siret: siret, insee_code: insee_code, client: client,
          read_package: false, read_package_from: 2.days.ago)
      }.to raise_error(Portail::HubAPI::SubscriptionUpdateRefused) { |error| expect(error.reason).to eq(:activation_date_passed) }
    end

    # Un réglage mal formé est un bug d'appel : le formulaire ne l'envoie pas.
    it "raises InvalidRequest, not reported, on a malformed setting" do
      client = HubApiV1::Testing::FakeClient.new
      client.add_subscription(build_v2_subscription(read_package: false))
      expect(Rails.error).not_to receive(:report)

      expect {
        described_class.update(id: id, siret: siret, insee_code: insee_code, client: client,
          read_package_from: 2.days.from_now)
      }.to raise_error(Portail::HubAPI::InvalidRequest)
    end

    it "raises Unavailable, reported, on a server error" do
      use_hub_api_fake_client
      stub_hub_api_v2_subscription_update_error(id, siret: siret, code_insee: insee_code)
      expect(Rails.error).to receive(:report).with(instance_of(HubApiV1::Client::ServerError), handled: true)

      expect {
        described_class.update(id: id, siret: siret, insee_code: insee_code, access_mode: "api")
      }.to raise_error(Portail::HubAPI::Unavailable)
    end
  end

  describe ".expire" do
    # Un vrai magasin, comme pour `fetch` : avec le `null_store` de test, rien n'est jamais gardé.
    it "forgets the cached list of the organisation" do
      expect(Rails).to receive(:cache).at_least(:once).and_return(ActiveSupport::Cache::MemoryStore.new)
      client = use_hub_api_fake_client
      client.add_subscription(build_v2_subscription)

      described_class.fetch(siret: siret, insee_code: insee_code)
      described_class.expire(siret: siret, insee_code: insee_code)
      described_class.fetch(siret: siret, insee_code: insee_code)

      expect(client.requests.size).to eq(2)
    end
  end

  describe ".fetch" do
    # Le cache de test est un `null_store` : sans vrai magasin, « lu une seule fois » passerait tout
    # seul et ne prouverait rien. Le magasin sérialise ce qu'il garde, comme celui de production.
    def with_a_real_cache
      expect(Rails).to receive(:cache).at_least(:once).and_return(ActiveSupport::Cache::MemoryStore.new)
    end

    it "reads the subscriptions of an organisation" do
      client = use_hub_api_fake_client
      client.add_subscription(build_v2_subscription)

      list = described_class.fetch(siret: siret, insee_code: insee_code)

      expect(list).to be_a(Portail::Subscription::List)
      expect(list.subscriptions.map { |subscription| subscription.data_stream_code }).to eq(["CERTDC"])
    end

    # Un appel par structure et par dix minutes, pour les flux proposés comme pour leurs noms, et
    # la relecture rend la liste entière, sérialisation comprise.
    it "reads the upstream once per organisation for ten minutes" do
      with_a_real_cache
      client = use_hub_api_fake_client
      client.add_subscription(build_v2_subscription)
      client.add_subscription(build_v2_subscription(id: "sub-2",
        organization: build_v2_recipient(siret: "13002526500013", code_insee: "75056")))

      first = described_class.fetch(siret: siret, insee_code: insee_code)
      second = described_class.fetch(siret: siret, insee_code: insee_code)
      described_class.fetch(siret: "13002526500013", insee_code: "75056")
      travel(9.minutes) { described_class.fetch(siret: siret, insee_code: insee_code) }

      expect(second).to eq(first)
      expect(client.requests.size).to eq(2)
    end

    it "reads the upstream again once ten minutes have passed" do
      with_a_real_cache
      client = use_hub_api_fake_client
      client.add_subscription(build_v2_subscription)

      described_class.fetch(siret: siret, insee_code: insee_code)
      travel(11.minutes) { described_class.fetch(siret: siret, insee_code: insee_code) }

      expect(client.requests.size).to eq(2)
    end

    # La clé porte la forme d'un abonnement : un attribut ajouté met le cache précédent hors jeu.
    it "namespaces its cache key by the shape of what it stores" do
      expect(described_class::CACHE_NAMESPACE)
        .to end_with("id-subscriber-data_stream_code-data_stream_name-read_package-create_package-read_package_from-access_mode")
    end

    # Une panne de transport, seul cas où la classe de la gem se bouchonne : déjà signalée par la
    # traduction, il ne reste qu'à journaliser et à laisser l'appelant décider.
    it "returns nothing, logged, when the upstream is unavailable" do
      use_hub_api_fake_client
      expect(HubApiV1::V2::Subscription).to receive(:list).and_raise(HubApiV1::Client::ServerError)

      list = nil
      events = capture_semantic_logger_events do
        list = described_class.fetch(siret: siret, insee_code: insee_code)
      end

      expect(list).to be_nil
      expect(events).to include(be_a_semantic_logger_event(level: :error, message_includes: "Abonnements indisponibles"))
    end

    # Une lecture qui échoue ne se met pas en cache : la suivante retente.
    it "does not remember a failure" do
      with_a_real_cache
      use_hub_api_fake_client
      expect(HubApiV1::V2::Subscription).to receive(:list).twice.and_raise(HubApiV1::Client::ServerError)

      2.times { described_class.fetch(siret: siret, insee_code: insee_code) }
    end
  end
end
