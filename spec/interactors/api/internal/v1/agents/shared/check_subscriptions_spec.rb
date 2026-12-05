# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::Agents::Shared::CheckSubscriptions do
  describe ".call" do
    # Le form d'une modification, réduit au contrat de l'étape : plusieurs rattachements à vérifier.
    def multi_membership_form(entries) = Struct.new(:requested_memberships).new(entries)

    def validated_form(**attributes)
      build(:api_internal_v1_agent_create_form, **attributes).tap(&:validate)
    end

    def subscriptions(*codes) = codes.map { build_v2_subscription(data_stream_code: it) }

    it "lets through every code the organisation is subscribed to" do
      client = use_hub_api_fake_client
      expect(HubApiV1::V2::Subscription).to receive(:list).with(siret: "21750056000016", code_insee: "75056", client:)
        .and_return(subscriptions("CERTDC", "AEC", "DECES"))
      form = validated_form(data_stream_codes: ["CERTDC", "AEC"])

      result = described_class.call(form:)

      expect(result).to be_success
      expect(result.refusals).to be_nil
      expect(result.unavailable).to be_nil
    end

    it "refuses each code the organisation is not subscribed to, on its requested membership" do
      stub_hub_api_v2_subscriptions(siret: "21750056000016", code_insee: "75056", subscriptions: subscriptions("CERTDC"))
      form = validated_form(data_stream_codes: ["AEC", "CERTDC", "DECES"])

      result = described_class.call(form:)

      expect(result).to be_success
      expect(result.refusals).to eq([
        [:not_subscribed, {code: "AEC", on: form}], [:not_subscribed, {code: "DECES", on: form}]
      ])
      expect(form.errors).to be_empty
    end

    it "reads the subscriptions of each organisation once, and judges each requested membership on its own" do
      client = use_hub_api_fake_client
      expect(HubApiV1::V2::Subscription).to receive(:list).with(siret: "21750056000016", code_insee: "75056", client:).once
        .and_return(subscriptions("CERTDC"))
      expect(HubApiV1::V2::Subscription).to receive(:list).with(siret: "21130055300016", code_insee: "13055", client:).once
        .and_return(subscriptions("DECES"))
      paris = validated_form(data_stream_codes: ["CERTDC"])
      marseille = validated_form(siret: "21130055300016", insee_code: "13055", data_stream_codes: ["DECES", "CERTDC"])
      other_paris = validated_form(data_stream_codes: ["CERTDC", "AEC"])

      result = described_class.call(form: multi_membership_form([paris, marseille, other_paris]))

      expect(result).to be_success
      expect(result.refusals).to eq([
        [:not_subscribed, {code: "CERTDC", on: marseille}], [:not_subscribed, {code: "AEC", on: other_paris}]
      ])
    end

    # Une habilitation détenue dont l'abonnement a pris fin ne bloque jamais la modification.
    it "judges only the codes a modification adds" do
      agent = habilitated_agent
      stub_hub_api_v2_subscriptions(siret: "21750056000016", code_insee: "75056", subscriptions: subscriptions("DECES"))
      form = agent_update_form(agent, {"memberships" => [
        {"id" => agent.memberships.sole.id, "data_stream_codes" => ["CERTDC", "DECES"]}
      ]}).tap(&:validate)

      result = described_class.call(form:)

      expect(result).to be_success
      expect(result.refusals).to be_nil
    end

    # Un administrateur local sans habilitation a accès à tous les flux : aucun code à vérifier.
    it "reads nothing for a local administrator without habilitation" do
      expect(HubApiV1::V2::Subscription).not_to receive(:list)
      form = validated_form(role: "local_administrator", data_stream_codes: [])

      result = described_class.call(form:)

      expect(result).to be_success
      expect(result.refusals).to be_nil
    end

    it "reads nothing for a modification that adds no code" do
      agent = habilitated_agent
      expect(HubApiV1::V2::Subscription).not_to receive(:list)
      form = agent_update_form(agent, {"memberships" => [{"id" => agent.memberships.sole.id, "job_title" => "DGS"}]})
        .tap(&:validate)

      expect(described_class.call(form:)).to be_success
    end

    # Un code inconnu du référentiel des flux ne peut être celui d'aucun abonnement.
    it "refuses a code unknown to the data stream referential as not subscribed" do
      stub_hub_api_v2_subscriptions(siret: "21750056000016", code_insee: "75056", subscriptions: subscriptions("CERTDC"))
      form = validated_form(data_stream_codes: ["CERTDC", "INCONNU"])

      result = described_class.call(form:)

      expect(result.refusals).to eq([[:not_subscribed, {code: "INCONNU", on: form}]])
    end

    it "reads nothing for a requested membership whose organisation is refused" do
      stub_hub_api_v2_subscriptions(siret: "21750056000016", code_insee: "75056", subscriptions: [])
      expect(HubApiV1::V2::Subscription).not_to receive(:list).with(hash_including(siret: "21130055300016"))
      paris = validated_form
      unknown_organization = validated_form(siret: "21130055300016", insee_code: "13055")
      refusals = [[:unknown_organization, {on: unknown_organization}]]

      result = described_class.call(form: multi_membership_form([paris, unknown_organization]), refusals: refusals.dup)

      expect(result.refusals).to eq(refusals + [[:not_subscribed, {code: "CERTDC", on: paris}]])
    end

    # Un SIRET mal formé a déjà son motif : il ne désigne aucune organisation dont lire les abonnements.
    it "reads nothing for a requested membership whose organisation is malformed" do
      expect(HubApiV1::V2::Subscription).not_to receive(:list)
      form = validated_form(siret: "123")

      result = described_class.call(form:)

      expect(result).to be_success
      expect(result.refusals).to be_nil
    end

    it "notes the subscriptions unavailable without refusing, keeps the reasons found before and reads nothing after" do
      client = use_hub_api_fake_client
      expect(HubApiV1::V2::Subscription).to receive(:list).with(siret: "21750056000016", code_insee: "75056", client:)
        .and_return([])
      expect(HubApiV1::V2::Subscription).to receive(:list).with(siret: "21130055300016", code_insee: "13055", client:)
        .and_raise(HubApiV1::Client::ServerError)
      expect(HubApiV1::V2::Subscription).not_to receive(:list).with(siret: "21690123100011", code_insee: "69123", client:)
      expect(Rails.logger).to receive(:error).with(/\ARéférentiel des abonnements indisponible — /)
      paris = validated_form
      marseille = validated_form(siret: "21130055300016", insee_code: "13055")
      lyon = validated_form(siret: "21690123100011", insee_code: "69123")

      result = described_class.call(form: multi_membership_form([paris, marseille, lyon]))

      expect(result).to be_success
      expect(result.refusals).to eq([[:not_subscribed, {code: "CERTDC", on: paris}]])
      expect(result.unavailable).to be(true)
    end

    # Après une panne du référentiel des organisations, une organisation peut n'avoir pas été vérifiée : inconnue,
    # elle ne serait abonnée à rien, et le motif tromperait.
    it "reads nothing once the organisation referential is known unavailable" do
      expect(HubApiV1::V2::Subscription).not_to receive(:list)

      result = described_class.call(form: validated_form, unavailable: true)

      expect(result).to be_success
      expect(result.refusals).to be_nil
    end
  end
end
