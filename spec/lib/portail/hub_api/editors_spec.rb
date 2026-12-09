# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::HubAPI::Editors do
  def editor_record(siret, name, **overrides)
    build_organization_record(type: "EDT", siret:, branch_code: "00001", name:, **overrides)
  end

  describe ".list" do
    it "translates the active editors of the referential into portal models" do
      client = HubApiV1::Testing::FakeClient.new
      client.add_organization(editor_record("35142130000036", "ARPÈGE", branch_code: "44109"))
      client.add_organization(editor_record("75580064600373", "BERGER-LEVRAULT", status: "Inactif"))
      client.add_organization(build_organization_record(type: "OSL", siret: "21750001600019"))

      expect(described_class.list(client:))
        .to eq([Portail::Editor.new(siret: "35142130000036", insee_code: "44109", name: "ARPÈGE")])
    end

    # Le référentiel compte une vingtaine d'éditeurs : une page de plus ne doit pas en perdre.
    it "reads the referential to its last page" do
      client = HubApiV1::Testing::FakeClient.new
      sirets = (1..105).map { format("%014d", it) }
      sirets.each { client.add_organization(editor_record(it, "Éditeur #{it}")) }

      expect(described_class.list(client:).map(&:siret)).to match_array(sirets)
      expect(client.requests_to(HubApiV1::Organization::PATH).map(&:params)).to eq([
        {type: "EDT", offSet: 0, maxResult: 100},
        {type: "EDT", offSet: 100, maxResult: 100}
      ])
    end

    it "reads a referential without editor in one call" do
      client = HubApiV1::Testing::FakeClient.new

      expect(described_class.list(client:)).to eq([])
      expect(client.requests_to(HubApiV1::Organization::PATH).size).to eq(1)
    end

    it "translates an upstream failure" do
      client = HubApiV1::Testing::FakeClient.new
      expect(HubApiV1::Organization).to receive(:search).and_raise(HubApiV1::Client::ServerError)

      expect { described_class.list(client:) }.to raise_error(Portail::HubAPI::Unavailable)
    end
  end

  describe ".fetch" do
    # Le cache de test est un `null_store` : sans vrai magasin, « lu une seule fois » passerait tout seul.
    def with_a_real_cache
      expect(Rails).to receive(:cache).at_least(:once).and_return(ActiveSupport::Cache::MemoryStore.new)
    end

    it "reads the referential every 15 minutes" do
      with_a_real_cache
      client = use_hub_api_fake_client
      client.add_organization(editor_record("35142130000036", "ARPÈGE"))

      first = described_class.fetch
      second = travel(14.minutes) { described_class.fetch }
      travel(16.minutes) { described_class.fetch }

      expect(second).to eq(first)
      expect(first.map(&:name)).to eq(["ARPÈGE"])
      expect(client.requests_to(HubApiV1::Organization::PATH).size).to eq(2)
    end

    it "reads the referential again when asked fresh, the cache replaced for the next reads" do
      with_a_real_cache
      client = use_hub_api_fake_client
      client.add_organization(editor_record("35142130000036", "ARPÈGE"))
      first = described_class.fetch
      client.add_organization(editor_record("75580064600373", "BERGER-LEVRAULT"))

      cached = described_class.fetch
      fresh = described_class.fetch(fresh: true)
      next_read = described_class.fetch

      expect(cached).to eq(first)
      expect(fresh.map(&:name)).to contain_exactly("ARPÈGE", "BERGER-LEVRAULT")
      expect(next_read).to eq(fresh)
      expect(client.requests_to(HubApiV1::Organization::PATH).size).to eq(2)
    end

    it "namespaces its cache key by the shape of what it stores" do
      expect(described_class::CACHE_NAMESPACE).to end_with("siret-insee_code-name")
    end

    it "returns nothing, logged, when the upstream is unavailable" do
      use_hub_api_fake_client
      expect(HubApiV1::Organization).to receive(:search).and_raise(HubApiV1::Client::ServerError)

      editors = :unset
      events = capture_semantic_logger_events { editors = described_class.fetch }

      expect(editors).to be_nil
      expect(events).to include(be_a_semantic_logger_event(level: :error, message_includes: "Éditeurs indisponibles"))
    end
  end
end
