# frozen_string_literal: true

require "rails_helper"

# La saisie du formulaire de réglages, partie de l'abonnement lu : trois attributs, écrits comme le
# navigateur les envoie.
RSpec.describe Portail::SubscriptionSettingsForm do
  around { |example| travel_to(Time.zone.local(2026, 12, 5, 10)) { example.run } }

  let(:reading) { build(:portail_subscription, read_package: true, read_package_from: Time.zone.local(2026, 1, 10)) }
  let(:scheduled) { build(:portail_subscription, read_package: false, read_package_from: Time.zone.local(2026, 12, 24)) }
  let(:off) { build(:portail_subscription, read_package: false) }
  let(:undecided) { build(:portail_subscription, read_package: false, access_mode: nil) }

  def form(subscription, **input) = described_class.new(subscription:, **input)

  def invalid_attributes(form) = form.tap(&:validate).errors.attribute_names

  describe "#activation" do
    it "starts from the state the upstream served" do
      expect([reading, scheduled, off].map { form(it).activation }).to eq(%w[reading scheduled off])
      expect(form(scheduled).activation_date).to eq(Date.new(2026, 12, 24))
      expect(form(reading).activation_date).to be_nil
      expect(form(reading).access_mode).to eq("portal")
    end
  end

  # Planifiée hors du portail à une heure du jour même : la date lue vaut aujourd'hui, et ne doit pas
  # bloquer un réglage qui n'y touche pas.
  it "lets the channel change alone on an activation scheduled later today" do
    later_today = form(build(:portail_subscription, read_package: false, read_package_from: Time.zone.local(2026, 12, 5, 18)),
      activation: "scheduled", activation_date: "2026-12-05", access_mode: "api")

    expect(later_today).to be_valid
    expect(later_today.changed_settings).to eq(access_mode: "api")
  end

  describe "#changed_settings" do
    it "suspends a subscription that reads" do
      expect(form(reading, activation: "off").changed_settings).to eq(read_package: false, read_package_from: nil)
    end

    it "activates a subscription now" do
      expect(form(off, activation: "reading").changed_settings).to eq(read_package: true, read_package_from: nil)
    end

    it "activates a subscription without a channel in the chosen one" do
      expect(form(undecided, activation: "reading", access_mode: "portal").changed_settings)
        .to eq(read_package: true, read_package_from: nil, access_mode: "portal")
    end

    # Minuit à Paris : 23 h UTC en hiver, comme les activations planifiées en production.
    it "schedules an activation at midnight in Paris" do
      changes = form(off, activation: "scheduled", activation_date: "2026-12-24").changed_settings

      expect(changes).to eq(read_package: false, read_package_from: Time.zone.local(2026, 12, 24))
      expect(changes[:read_package_from].utc.iso8601).to eq("2026-12-23T23:00:00Z")
    end

    it "moves a scheduled activation" do
      expect(form(scheduled, activation: "scheduled", activation_date: "2026-12-31").changed_settings)
        .to eq(read_package: false, read_package_from: Time.zone.local(2026, 12, 31))
    end

    it "sends nothing for a scheduled activation kept at its date" do
      expect(form(scheduled, activation: "scheduled", activation_date: "2026-12-24").changed_settings).to eq({})
    end

    it "cancels a scheduled activation" do
      expect(form(scheduled, activation: "off").changed_settings).to eq(read_package: false, read_package_from: nil)
    end

    it "brings a scheduled activation forward to now" do
      expect(form(scheduled, activation: "reading").changed_settings).to eq(read_package: true, read_package_from: nil)
    end

    it "changes the channel alone" do
      expect(form(reading, access_mode: "api").changed_settings).to eq(access_mode: "api")
    end

    it "sends nothing when nothing changed" do
      expect(form(reading, activation: "reading", access_mode: "portal").changed_settings).to eq({})
    end

    it "ignores a date sent with an activation that takes none" do
      expect(form(off, activation: "reading", activation_date: "2026-12-24").changed_settings)
        .to eq(read_package: true, read_package_from: nil)
    end
  end

  # Ce que le message de confirmation dit : l'activation planifiée annulée n'est pas une désactivation.
  describe "#activation_change" do
    it "names what the input does to the reception" do
      expect(form(off, activation: "reading").activation_change).to eq(:activated)
      expect(form(off, activation: "scheduled", activation_date: "2026-12-24").activation_change).to eq(:scheduled)
      expect(form(scheduled, activation: "scheduled", activation_date: "2026-12-31").activation_change).to eq(:scheduled)
      expect(form(scheduled, activation: "off").activation_change).to eq(:cancelled)
      expect(form(reading, activation: "off").activation_change).to eq(:deactivated)
    end

    it "is nil when the reception does not change" do
      expect(form(reading, access_mode: "api").activation_change).to be_nil
      expect(form(scheduled, activation: "scheduled", activation_date: "2026-12-24").activation_change).to be_nil
    end
  end

  describe "validations" do
    it "accepts the activations open from each state" do
      expect(form(reading).activation_options).to eq(%w[reading off])
      expect(form(scheduled).activation_options).to eq(%w[reading scheduled off])
      expect(form(off).activation_options).to eq(%w[reading scheduled off])
    end

    # La date d'un abonnement qui lit déjà ne se change pas : hub-api le refuserait.
    it "refuses to schedule a subscription that already reads" do
      settings = form(reading, activation: "scheduled", activation_date: "2026-12-24")

      expect(settings).to be_invalid
      expect(settings.errors.of_kind?(:activation, :inclusion)).to be(true)
    end

    it "refuses an unknown activation" do
      expect(form(off, activation: "bogus")).to be_invalid
    end

    {
      "no date" => "", "today" => "2026-12-05", "a past date" => "2026-11-30", "an unreadable date" => "abc"
    }.each do |label, date|
      it "refuses to schedule at #{label}" do
        settings = form(off, activation: "scheduled", activation_date: date)

        expect { settings.validate }.not_to raise_error
        expect(settings.errors).to include(:activation_date)
      end
    end

    it "schedules up to twelve months ahead, and no further" do
      expect(form(off, activation: "scheduled", activation_date: "2027-12-05", access_mode: "api")).to be_valid

      settings = form(off, activation: "scheduled", activation_date: "2027-12-06", access_mode: "api")

      expect(settings.tap(&:validate).errors.full_messages)
        .to eq(["Date d'activation : choisissez un jour dans les douze mois, au plus tard le 05/12/2027"])
    end

    it "says once that the date is missing" do
      settings = form(off, activation: "scheduled", activation_date: "", access_mode: "portal")

      expect(settings.tap(&:validate).errors.full_messages)
        .to eq(["Date d'activation : indiquez le jour où la structure commencera à recevoir les télédossiers"])
    end

    it "requires a channel to read now or later" do
      expect(invalid_attributes(form(undecided, activation: "reading"))).to include(:access_mode)
      expect(invalid_attributes(form(undecided, activation: "scheduled", activation_date: "2026-12-24")))
        .to include(:access_mode)
    end

    it "refuses to clear a channel, or to set an unknown one" do
      expect(invalid_attributes(form(off, activation: "off", access_mode: ""))).to include(:access_mode)
      expect(invalid_attributes(form(off, access_mode: "other"))).to include(:access_mode)
    end

    it "leaves a subscription without a channel off" do
      expect(form(undecided, activation: "off", access_mode: "")).to be_valid
    end

    it "accepts a scheduled activation in a channel" do
      expect(form(undecided, activation: "scheduled", activation_date: "2026-12-24", access_mode: "api")).to be_valid
    end
  end
end
