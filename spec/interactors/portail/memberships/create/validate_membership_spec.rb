# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Memberships::Create::ValidateMembership do
  describe ".call" do
    def subscriptions
      build(:portail_subscription_list, subscriptions: [
        build(:portail_subscription, data_stream_code: "CERTDC"),
        build(:portail_subscription, id: "sub-2", data_stream_code: "AEC"),
        build(:portail_subscription, id: "sub-3", data_stream_code: "RECENSEMENT", read_package: false),
        build(:portail_subscription, id: "sub-4", data_stream_code: "DEMO", access_mode: "api"),
        build(:portail_subscription, id: "sub-5", data_stream_code: "NOUVEAU", access_mode: nil, read_package: false)
      ])
    end

    def addition(email: "alice.martin@ville.fr", role: "member", data_stream_codes: ["CERTDC"])
      create(:organization_link).memberships.build(email:, role:, data_stream_codes:)
    end

    # Un abonnement qui n'est pas en vigueur compte, au portail ou sans canal encore choisi : l'habilitation est
    # prise à l'avance.
    it "lets through a member habilitated on data streams subscribed outside the API, in force or not" do
      membership = addition(data_stream_codes: ["CERTDC", "AEC", "RECENSEMENT", "NOUVEAU"])

      result = described_class.call(membership:, subscriptions:)

      expect(result).to be_success
      expect(membership.errors).to be_empty
    end

    it "lets through a local administrator without habilitation" do
      membership = addition(role: "local_administrator", data_stream_codes: [])

      expect(described_class.call(membership:, subscriptions:)).to be_success
    end

    # L'étendue choisie au formulaire : « all », « some », ou rien quand le navigateur ne l'a pas envoyée.
    # Seul l'administrateur local la choisit ; celle qu'un membre a laissée cochée en changeant de rôle ne
    # compte pas.
    {
      "a local administrator on every data stream" => {role: "local_administrator", codes: [], scope: "all"},
      "a local administrator restricted to some data streams" => {role: "local_administrator", codes: ["CERTDC"], scope: "some"},
      "a member left with the scope of every data stream" => {role: "member", codes: ["CERTDC"], scope: "all"}
    }.each do |case_name, data|
      it "lets through #{case_name}" do
        membership = addition(role: data[:role], data_stream_codes: data[:codes])

        expect(described_class.call(membership:, subscriptions:, data_stream_scope: data[:scope])).to be_success
      end
    end

    # Sans case cochée, la liste vide donnerait tous les flux : le contraire du choix fait.
    it "stops a local administrator restricted to some data streams without any" do
      membership = addition(role: "local_administrator", data_stream_codes: [])

      result = described_class.call(membership:, subscriptions:, data_stream_scope: "some")

      expect(result).to be_failure
      expect(membership.errors.details).to eq(data_stream_codes: [{error: :required_when_restricted}])
      expect(membership.errors.full_messages_for(:data_stream_codes)).to eq([
        "Habilitations doit compter au moins un flux quand seuls certains flux sont choisis"
      ])
    end

    # Toutes les erreurs ensemble : celles des modèles, l'agent compris, puis chaque code sans abonnement au
    # portail (INCONNU : aucun abonnement ; DEMO : abonnement par l'API, sans dossiers au portail).
    it "stops with every error on the membership, one per code outside the subscriptions through the portal" do
      membership = addition(email: "alice", data_stream_codes: ["CERTDC", "INCONNU", "DEMO"])

      result = described_class.call(membership:, subscriptions:)

      expect(result).to be_failure
      expect(membership.errors.details).to eq(
        email: [{error: :invalid, value: "alice"}],
        data_stream_codes: [{error: :not_subscribed, code: "INCONNU"}, {error: :not_subscribed, code: "DEMO"}]
      )
      expect(membership.errors.full_messages_for(:data_stream_codes)).to eq([
        "Habilitations contient un flux auquel l'organisation n'est pas abonnée par le portail : « INCONNU »",
        "Habilitations contient un flux auquel l'organisation n'est pas abonnée par le portail : « DEMO »"
      ])
    end

    # Le formulaire n'a qu'un champ d'adresse : ce que l'agent nouveau en refuse s'y affiche.
    it "reports the errors of the new agent's address on the email" do
      blank = addition(email: "")
      invalid = addition(email: "alice")

      expect(described_class.call(membership: blank, subscriptions:)).to be_failure
      expect(blank.errors.details).to eq(email: [{error: :blank}])
      expect(blank.errors.full_messages).to eq(["Adresse électronique doit être rempli(e)"])
      expect(described_class.call(membership: invalid, subscriptions:)).to be_failure
      expect(invalid.errors.details).to eq(email: [{error: :invalid, value: "alice"}])
      expect(invalid.errors.full_messages).to eq(["Adresse électronique n'est pas valide"])
    end

    # Un agent créé entre-temps sous la même adresse : l'enregistrement le rattache, ce n'est pas un refus.
    it "leaves to the writing an address taken since the agent was looked up" do
      membership = addition
      create(:agent, email: "alice.martin@ville.fr")

      expect(described_class.call(membership:, subscriptions:)).to be_success
      expect(membership.agent.errors.details).to eq(email: [{error: :taken, value: "alice.martin@ville.fr"}])
    end

    it "accepts a known agent, whose address it does not judge" do
      known = create(:agent, email: "alice.martin@ville.fr")
      known.update_column(:email, "not an address")
      membership = create(:organization_link).memberships.build(agent: known, data_stream_codes: ["CERTDC"])

      expect(described_class.call(membership:, subscriptions:)).to be_success
    end

    it "stops at a member without habilitation" do
      membership = addition(data_stream_codes: [])

      result = described_class.call(membership:, subscriptions:)

      expect(result).to be_failure
      expect(membership.errors.details).to eq(data_stream_codes: [{error: :required_for_member}])
    end
  end
end
