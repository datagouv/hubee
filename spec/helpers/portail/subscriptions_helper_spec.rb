# frozen_string_literal: true

require "rails_helper"

# Les champs d'un abonnement à l'écran, avec leur repli.
RSpec.describe Portail::SubscriptionsHelper, type: :helper do
  # Un libellé court qui se lit d'un coup d'œil, la précision dessous quand elle apprend quelque chose.
  frequencies = {
    "per_delivery" => {label: "À chaque télédossier", hint: "Un courriel dès qu'un télédossier arrive"},
    "daily" => {label: "Une fois par jour", hint: "Un récapitulatif des télédossiers en attente, le matin"},
    "twice_daily" => {label: "Deux fois par jour",
                      hint: "Un récapitulatif des télédossiers en attente, le matin et à midi"},
    "none" => {label: "Aucun courriel", hint: nil},
    "unknown" => {label: "Non renseignée", hint: nil}
  }

  describe "#subscription_recipients_count" do
    it "says how many addresses will be notified, none apart" do
      expect([0, 1, 3].map { helper.subscription_recipients_count(it) }).to eq([
        "Aucune adresse ne sera prévenue", "1 adresse sera prévenue", "3 adresses seront prévenues"
      ])
    end
  end

  describe "#subscription_email_frequency" do
    it "names each frequency shortly" do
      frequencies.each do |frequency, texts|
        configuration = build(:portail_delivery_email_configuration, frequency: frequency)

        expect(helper.subscription_email_frequency(configuration)).to eq(texts[:label]), frequency
      end
    end
  end

  describe "#subscription_email_frequency_hint" do
    it "explains what each frequency sends, nothing when the label says it all" do
      frequencies.each do |frequency, texts|
        configuration = build(:portail_delivery_email_configuration, frequency: frequency)

        expect(helper.subscription_email_frequency_hint(configuration)).to eq(texts[:hint]), frequency
      end
    end
  end

  describe "#subscription_editor_name" do
    it "names the editor as the referential does, by its identifiers without a name" do
      expect(helper.subscription_editor_name(build(:portail_editor))).to eq("ARPÈGE")
      expect(helper.subscription_editor_name(build(:portail_editor, name: nil)))
        .to eq("SIRET 35142130000036 · Code INSEE 44109")
    end
  end

  describe "#subscription_access_mode" do
    # La liste garde le tiret ; le détail, qui a la place de le dire, passe son propre repli.
    it "names the access mode, falls back to the given text when unset" do
      expect(helper.subscription_access_mode(build(:portail_subscription, access_mode: "api"))).to eq("API")
      expect(helper.subscription_access_mode(build(:portail_subscription, access_mode: nil))).to eq("—")
      expect(helper.subscription_access_mode(build(:portail_subscription, access_mode: nil), missing: "Non renseignée"))
        .to eq("Non renseignée")
    end
  end

  describe "#subscription_activity" do
    def badge(subscription) = Capybara.string(helper.subscription_activity(subscription)).find("p.fr-badge")

    it "badges a reading subscription as active" do
      expect(badge(build(:portail_subscription, read_package: true))).to have_text("Actif")
        .and match_css(".fr-badge--success")
    end

    # Minuit à Paris, comme les activations planifiées en production : le jour reste le 24.
    it "badges a scheduled activation with its date" do
      subscription = build(:portail_subscription, read_package: false, read_package_from: Time.zone.local(2026, 12, 24))

      expect(badge(subscription)).to have_text("Activation le 24/12/2026").and match_css(".fr-badge--info")
    end

    it "invites to activate a subscription never activated" do
      expect(badge(build(:portail_subscription, read_package: false, read_package_from: nil, access_mode: nil)))
        .to have_text("À activer").and match_css(".fr-badge--warning")
    end

    it "badges a subscription that does not read as inactive" do
      badge = badge(build(:portail_subscription, read_package: false))

      expect(badge).to have_text("Inactif")
      expect(badge).not_to match_css(".fr-badge--success, .fr-badge--info")
    end
  end

  describe "#masked_credential" do
    # La longueur ne transparaît pas : le masque est le même pour un identifiant et un secret.
    it "keeps the first four characters and hides the rest behind a fixed mask" do
      # Tiré au hasard : aucune chaîne qui ressemble à un secret dans le dépôt (GitGuardian).
      secret = SecureRandom.hex(16)

      expect(helper.masked_credential("SI-99999999911111-00001-CERTDC")).to eq("SI-9••••••••")
      expect(helper.masked_credential(secret)).to eq("#{secret.first(4)}••••••••")
    end
  end
end
