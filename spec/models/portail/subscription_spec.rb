# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Subscription do
  describe "#readable_via_portal?" do
    # Les deux conditions, éprouvées séparément : l'une sans l'autre ne suffit pas.
    it "is true for a reading subscription served through the portal only" do
      expect(build(:portail_subscription)).to be_readable_via_portal
      expect(build(:portail_subscription, read_package: false)).not_to be_readable_via_portal
      expect(build(:portail_subscription, access_mode: "api")).not_to be_readable_via_portal
    end
  end

  describe "#data_stream_display_name" do
    it "is the data stream name, the code standing in for a missing one" do
      expect(build(:portail_subscription, data_stream_code: "AEC", data_stream_name: "État civil").data_stream_display_name)
        .to eq("État civil")
      expect(build(:portail_subscription, data_stream_code: "AEC").data_stream_display_name).to eq("AEC")
    end
  end

  describe "#api_access?" do
    # Un canal non renseigné n'est pas l'API : rien n'y montrerait un éditeur.
    it "is true for the API access mode only" do
      expect(build(:portail_subscription, access_mode: "api")).to be_api_access
      expect(build(:portail_subscription, access_mode: "portal")).not_to be_api_access
      expect(build(:portail_subscription, access_mode: nil)).not_to be_api_access
    end
  end

  describe "#channel_undecided?" do
    # Un abonnement tout juste créé n'a pas encore de canal : ni portail ni API.
    it "is true without an access mode only" do
      expect(build(:portail_subscription, access_mode: nil)).to be_channel_undecided
      expect(build(:portail_subscription, access_mode: "portal")).not_to be_channel_undecided
      expect(build(:portail_subscription, access_mode: "api")).not_to be_channel_undecided
    end
  end

  describe "#credentials_available?" do
    # Inactif, l'abonnement ne sert à rien à son logiciel : ses identifiants non plus.
    it "is true for an active API subscription" do
      expect(build(:portail_subscription, access_mode: "api", read_package: true)).to be_credentials_available
      expect(build(:portail_subscription, access_mode: "api", read_package: false)).not_to be_credentials_available
      expect(build(:portail_subscription, access_mode: "portal", read_package: true)).not_to be_credentials_available
      expect(build(:portail_subscription, access_mode: nil, read_package: true)).not_to be_credentials_available
    end

    # Planifiée, l'activation a déjà créé le client OAuth, que l'amont sert : l'organisation prépare
    # son logiciel avant la date.
    it "is true for a scheduled API activation" do
      expect(build(:portail_subscription, access_mode: "api", read_package: false, read_package_from: 3.days.from_now))
        .to be_credentials_available
      expect(build(:portail_subscription, access_mode: "portal", read_package: false, read_package_from: 3.days.from_now))
        .not_to be_credentials_available
    end
  end

  describe "#scheduled_activation?" do
    it "is true when the subscription will read from a date" do
      expect(build(:portail_subscription, read_package: false, read_package_from: 3.days.from_now)).to be_scheduled_activation
    end

    it "is false for a subscription that reads, or that reads at no date" do
      expect(build(:portail_subscription, read_package: true, read_package_from: 3.days.ago)).not_to be_scheduled_activation
      expect(build(:portail_subscription, read_package: false, read_package_from: nil)).not_to be_scheduled_activation
    end
  end

  describe "#awaiting_activation?" do
    # L'activation initiale seulement : un abonnement qui a déjà eu un canal se réactive, il ne s'active pas.
    it "is true for a subscription that does not read, at no date, without a channel" do
      expect(build(:portail_subscription, read_package: false, read_package_from: nil, access_mode: nil))
        .to be_awaiting_activation
    end

    it "is false once the subscription reads, will read, or has a channel" do
      expect(build(:portail_subscription, read_package: true, access_mode: nil)).not_to be_awaiting_activation
      expect(build(:portail_subscription, read_package: false, read_package_from: 3.days.from_now, access_mode: nil))
        .not_to be_awaiting_activation
      expect(build(:portail_subscription, read_package: false, access_mode: "portal")).not_to be_awaiting_activation
      expect(build(:portail_subscription, read_package: false, access_mode: "api")).not_to be_awaiting_activation
    end
  end

  # Lu, l'abonnement voyage dans le cache, la liste et les policies comme une valeur.
  describe "as a read value" do
    it "equals a subscription with the same attributes" do
      subscription = build(:portail_subscription, read_package_from: Time.zone.local(2026, 12, 24))
      same = build(:portail_subscription, read_package_from: Time.zone.local(2026, 12, 24))

      expect(subscription).to eq(same)
      expect(subscription.hash).to eq(same.hash)
      expect(subscription).not_to eq(build(:portail_subscription, read_package: false))
    end

    it "survives a round trip through the cache serialisation" do
      subscription = build(:portail_subscription, read_package_from: Time.zone.local(2026, 12, 24))

      expect(Marshal.load(Marshal.dump(subscription))).to eq(subscription)
    end
  end
end
