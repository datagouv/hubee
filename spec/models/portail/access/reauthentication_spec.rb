# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Access::Reauthentication do
  let(:provider_session) { create(:provider_session) }
  let(:purpose) { described_class.purpose(:credentials, "subscription-a") }

  def prove(purpose: self.purpose)
    described_class.record!(provider_session, purpose:, id_token: "fresh-id-token", acr: "eidas1-mfa", amr: ["mfa"])
  end

  def satisfied?(action: :credentials, subject_id: "subscription-a", **)
    described_class.satisfied?(provider_session, action:, subject_id:, **)
  end

  def consume!(action: :credentials, subject_id: "subscription-a")
    described_class.consume!(provider_session, action:, subject_id:)
  end

  before { freeze_time }

  it "names a purpose after the action and its subject" do
    expect(purpose).to eq("credentials:subscription-a")
  end

  # Chaque action sensible est classée une seule fois : le garde et l'affichage en tirent le niveau.
  it "classes the consultation of credentials as very sensitive" do
    expect(described_class.level(:credentials)).to eq(:very_sensitive)
  end

  # Elle ouvre à l'organisation les télédossiers d'un flux : autant que le secret d'un client OAuth.
  it "classes the subscription settings as very sensitive" do
    expect(described_class.level(:subscription_settings)).to eq(:very_sensitive)
  end

  it "classes the addition and the update of an agent, and the activation of a subscription, as sensitive" do
    expect(described_class.level(:agent_addition)).to eq(:sensitive)
    expect(described_class.level(:agent_update)).to eq(:sensitive)
    expect(described_class.level(:subscription_activation)).to eq(:sensitive)
  end

  it "rejects an action that is not classed" do
    expect { described_class.level(:export) }.to raise_error(ArgumentError, /export/)
  end

  # La durée suit le niveau, sauf pour les réglages : un formulaire à remplir, que 5 minutes ne
  # laisseraient pas toujours le temps d'envoyer.
  describe ".window" do
    it "gives 5 minutes to the credentials, 15 to the subscription settings or activation and to the addition or update of an agent" do
      expect(described_class.window(:credentials)).to eq(5.minutes)
      expect(described_class.window(:subscription_settings)).to eq(15.minutes)
      expect(described_class.window(:agent_addition)).to eq(15.minutes)
      expect(described_class.window(:agent_update)).to eq(15.minutes)
      expect(described_class.window(:subscription_activation)).to eq(15.minutes)
    end
  end

  # Le réglage d'un abonnement : l'activation initiale d'un flux de SECOND_FACTOR_ACTIVATION_DATA_STREAMS au
  # second facteur, tout le reste à l'identité vérifiée.
  describe ".subscription_action" do
    subscriptions = {
      "a CERTDC subscription awaiting its activation" =>
        {attributes: {read_package: false, access_mode: nil}, action: :subscription_activation},
      "a CERTDC subscription inactive with a channel" =>
        {attributes: {read_package: false, access_mode: "portal"}, action: :subscription_settings},
      "a CERTDC subscription that reads" =>
        {attributes: {read_package: true, access_mode: "api"}, action: :subscription_settings},
      "a CERTDC subscription with a scheduled activation" =>
        {attributes: {read_package: false, read_package_from: 3.days.from_now, access_mode: nil},
         action: :subscription_settings},
      "a subscription to another data stream awaiting its activation" =>
        {attributes: {data_stream_code: "SNATED", read_package: false, access_mode: nil}, action: :subscription_settings}
    }

    subscriptions.each do |subscription, expected|
      it "is #{expected[:action]} for #{subscription}" do
        expect(described_class.subscription_action(build(:portail_subscription, **expected[:attributes])))
          .to eq(expected[:action])
      end
    end
  end

  # Ce que la reconnexion demande à ProConnect, selon le niveau de l'action.
  describe ".essential_acr" do
    it "demands a second factor for a sensitive action, a verified identity for a very sensitive one" do
      expect(described_class.essential_acr(:agent_addition)).to eq(%w[eidas0-mfa eidas1-mfa eidas2 eidas3])
      expect(described_class.essential_acr(:subscription_activation)).to eq(%w[eidas0-mfa eidas1-mfa eidas2 eidas3])
      expect(described_class.essential_acr(:credentials)).to eq(%w[eidas1-mfa eidas2 eidas3])
    end
  end

  # Ce qu'une page peut dire d'une action sensible, sans rien ouvrir : un état nommé, jamais un nil
  # à interpréter.
  describe ".status" do
    def status(subject_id = "subscription-a")
      described_class.status(provider_session, action: :credentials, subject_id:)
    end

    it "is unlocked until the end of the window of a proof for this action on this subject" do
      prove

      expect(status).to have_attributes(unlocked?: true, unlocked_until: 5.minutes.from_now)
    end

    it "is locked without a proof, for another subject, or once consumed" do
      expect(status).to have_attributes(unlocked?: false, unlocked_until: nil)

      prove
      expect(status("subscription-b").unlocked?).to be(false)

      consume!
      expect(status.unlocked?).to be(false)
    end

    it "is locked once the window has passed" do
      prove
      travel 5.minutes + 1.second

      expect(status.unlocked?).to be(false)
    end

    # Débloquée selon la marge ; l'échéance montrée reste celle de la preuve, jamais avancée de la marge.
    it "unlocks with the real deadline of the proof, and locks within the margin" do
      prove
      travel 5.minutes

      expect(described_class.status(provider_session, action: :agent_addition, subject_id: "x", margin: 5.minutes))
        .to have_attributes(unlocked?: true, unlocked_until: 10.minutes.from_now)

      travel 6.minutes
      expect(described_class.status(provider_session, action: :agent_addition, subject_id: "x", margin: 5.minutes))
        .to have_attributes(unlocked?: false, unlocked_until: nil)
    end
  end

  it "is not satisfied without any reauthentication" do
    expect(satisfied?(action: :agent_addition)).to be(false)
    expect(satisfied?).to be(false)
  end

  it "records the proof along with the session's new ProConnect token" do
    prove

    expect(provider_session.reload).to have_attributes(reauthenticated_at: Time.current, reauthenticated_for: purpose,
      reauthentication_consumed_at: nil, provider_id_token: "fresh-id-token", acr: "eidas1-mfa", amr: ["mfa"])
  end

  # Une réauthentification prouve la fraîcheur, quelle que soit l'action qui l'a demandée.
  it "satisfies the sensitive level within 15 minutes, consumed or not" do
    prove
    consume!

    travel 14.minutes
    expect(satisfied?(action: :agent_addition, subject_id: "1")).to be(true)

    travel 2.minutes
    expect(satisfied?(action: :agent_addition, subject_id: "1")).to be(false)
  end

  # La marge : la preuve doit valoir encore au moins ce temps-là.
  it "refuses a sensitive proof that expires within the margin" do
    prove
    travel 10.minutes

    expect(satisfied?(action: :agent_addition, subject_id: "1", margin: 5.minutes)).to be(true)

    travel 1.second
    expect(satisfied?(action: :agent_addition, subject_id: "1", margin: 5.minutes)).to be(false)
    expect(satisfied?(action: :agent_addition, subject_id: "1")).to be(true)
  end

  # Une identité vérifiée vaut a fortiori second facteur : la preuve faite pour les identifiants
  # débloque l'ajout d'un agent pendant 15 minutes, même consommée.
  it "unlocks a sensitive action with a proof made for credentials" do
    prove(purpose: described_class.purpose(:credentials, "42"))
    consume!(subject_id: "42")

    expect(satisfied?(action: :agent_addition, subject_id: "x")).to be(true)
  end

  {agent_addition: :agent_update, agent_update: :agent_addition}.each do |proven, action|
    it "unlocks #{action} with a proof made for #{proven}" do
      prove(purpose: described_class.purpose(proven, "1"))

      expect(satisfied?(action:, subject_id: "1")).to be(true)
    end
  end

  # La preuve très sensible est consommée par l'action même : une marge n'y a pas d'objet, et l'ignorer
  # laisserait croire à une protection.
  it "refuses a margin at the very sensitive level" do
    prove

    expect { satisfied?(margin: 1.minute) }.to raise_error(ArgumentError, /très sensible/)
    expect(satisfied?(margin: 0.seconds)).to be(true)
  end

  it "satisfies the very sensitive level only for its purpose, within 5 minutes, once" do
    prove

    travel 4.minutes
    expect(satisfied?).to be(true)
    expect(satisfied?(subject_id: "subscription-b")).to be(false)

    consume!
    expect(satisfied?).to be(false)
  end

  it "lets a very sensitive proof expire after 5 minutes" do
    prove

    travel 6.minutes

    expect(satisfied?).to be(false)
    expect(consume!).to be(false)
  end

  # Le même niveau que les identifiants, sur une durée plus longue : identité vérifiée, cet abonnement,
  # une seule écriture.
  describe "the subscription settings" do
    let(:purpose) { described_class.purpose(:subscription_settings, "subscription-a") }

    it "lets the proof be consumed once within 15 minutes, for this subscription only" do
      prove

      travel 14.minutes
      expect(satisfied?(action: :subscription_settings)).to be(true)
      expect(satisfied?(action: :subscription_settings, subject_id: "subscription-b")).to be(false)
      expect(consume!(action: :subscription_settings)).to be(true)
      expect(consume!(action: :subscription_settings)).to be(false)
    end

    it "lets the proof expire after 15 minutes" do
      prove

      travel 15.minutes + 1.second

      expect(satisfied?(action: :subscription_settings)).to be(false)
      expect(consume!(action: :subscription_settings)).to be(false)
    end
  end

  it "consumes a proof only once" do
    prove

    expect(consume!).to be(true)
    expect(consume!).to be(false)
  end

  it "does not consume a proof obtained for another purpose" do
    prove(purpose: described_class.purpose(:credentials, "subscription-b"))

    expect(consume!).to be(false)
  end

  # Une nouvelle réauthentification remplace la précédente, consommée ou non.
  it "renews a consumed proof with a new reauthentication" do
    prove
    consume!

    prove

    expect(consume!).to be(true)
  end
end
