# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Access::Reauthentication do
  let(:provider_session) { create(:provider_session) }
  let(:purpose) { described_class.purpose(:credentials, "subscription-a") }

  def prove(purpose: self.purpose)
    described_class.record!(provider_session, purpose:, id_token: "fresh-id-token", acr: "eidas1-mfa", amr: ["mfa"])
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

  it "classes the addition of an agent as sensitive" do
    expect(described_class.level(:agent_addition)).to eq(:sensitive)
  end

  it "rejects an action that is not classed" do
    expect { described_class.level(:export) }.to raise_error(ArgumentError, /export/)
  end

  # Ce que la reconnexion demande à ProConnect, selon le niveau de l'action.
  describe ".essential_acr" do
    it "demands a second factor for a sensitive action, a verified identity for a very sensitive one" do
      expect(described_class.essential_acr(:agent_addition)).to eq(%w[eidas0-mfa eidas1-mfa eidas2 eidas3])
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

      described_class.consume!(provider_session, purpose:)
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
    expect(described_class.satisfied?(provider_session, level: :sensitive, purpose:)).to be(false)
    expect(described_class.satisfied?(provider_session, level: :very_sensitive, purpose:)).to be(false)
  end

  it "records the proof along with the session's new ProConnect token" do
    prove

    expect(provider_session.reload).to have_attributes(reauthenticated_at: Time.current, reauthenticated_for: purpose,
      reauthentication_consumed_at: nil, provider_id_token: "fresh-id-token", acr: "eidas1-mfa", amr: ["mfa"])
  end

  # Une réauthentification prouve la fraîcheur, quelle que soit l'action qui l'a demandée.
  it "satisfies the sensitive level within 15 minutes, consumed or not" do
    prove
    described_class.consume!(provider_session, purpose:)

    travel 14.minutes
    expect(described_class.satisfied?(provider_session, level: :sensitive, purpose: "other:1")).to be(true)

    travel 2.minutes
    expect(described_class.satisfied?(provider_session, level: :sensitive, purpose: "other:1")).to be(false)
  end

  # La marge : la preuve doit valoir encore au moins ce temps-là.
  it "refuses a sensitive proof that expires within the margin" do
    prove
    travel 10.minutes

    expect(described_class.satisfied?(provider_session, level: :sensitive, purpose: "other:1", margin: 5.minutes))
      .to be(true)

    travel 1.second
    expect(described_class.satisfied?(provider_session, level: :sensitive, purpose: "other:1", margin: 5.minutes))
      .to be(false)
    expect(described_class.satisfied?(provider_session, level: :sensitive, purpose: "other:1")).to be(true)
  end

  # Une identité vérifiée vaut a fortiori second facteur : la preuve faite pour les identifiants
  # débloque l'ajout d'un agent pendant 15 minutes, même consommée.
  it "unlocks a sensitive action with a proof made for credentials" do
    prove(purpose: described_class.purpose(:credentials, "42"))
    described_class.consume!(provider_session, purpose: described_class.purpose(:credentials, "42"))

    expect(described_class.satisfied?(provider_session, level: :sensitive,
      purpose: described_class.purpose(:agent_addition, "x"))).to be(true)
  end

  # La preuve très sensible est consommée par l'action même : une marge n'y a pas d'objet, et l'ignorer
  # laisserait croire à une protection.
  it "refuses a margin at the very sensitive level" do
    prove

    expect { described_class.satisfied?(provider_session, level: :very_sensitive, purpose:, margin: 1.minute) }
      .to raise_error(ArgumentError, /très sensible/)
    expect(described_class.satisfied?(provider_session, level: :very_sensitive, purpose:, margin: 0.seconds)).to be(true)
  end

  it "satisfies the very sensitive level only for its purpose, within 5 minutes, once" do
    prove

    travel 4.minutes
    expect(described_class.satisfied?(provider_session, level: :very_sensitive, purpose:)).to be(true)
    expect(described_class.satisfied?(provider_session, level: :very_sensitive,
      purpose: described_class.purpose(:credentials, "subscription-b"))).to be(false)

    described_class.consume!(provider_session, purpose:)
    expect(described_class.satisfied?(provider_session, level: :very_sensitive, purpose:)).to be(false)
  end

  it "lets a very sensitive proof expire after 5 minutes" do
    prove

    travel 6.minutes

    expect(described_class.satisfied?(provider_session, level: :very_sensitive, purpose:)).to be(false)
    expect(described_class.consume!(provider_session, purpose:)).to be(false)
  end

  it "consumes a proof only once" do
    prove

    expect(described_class.consume!(provider_session, purpose:)).to be(true)
    expect(described_class.consume!(provider_session, purpose:)).to be(false)
  end

  it "does not consume a proof obtained for another purpose" do
    prove(purpose: described_class.purpose(:credentials, "subscription-b"))

    expect(described_class.consume!(provider_session, purpose:)).to be(false)
  end

  # Une nouvelle réauthentification remplace la précédente, consommée ou non.
  it "renews a consumed proof with a new reauthentication" do
    prove
    described_class.consume!(provider_session, purpose:)

    prove

    expect(described_class.consume!(provider_session, purpose:)).to be(true)
  end
end
