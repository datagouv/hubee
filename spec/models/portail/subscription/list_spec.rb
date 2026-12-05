# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::Subscription::List do
  describe "#portal_data_stream_codes" do
    # Deux abonnements sur un même flux ne le donnent qu'une fois ; un abonnement par l'API ou
    # sans lecture ne compte pas. L'ordre est l'affaire de l'appelant.
    it "projects the distinct data streams read through the portal" do
      list = build(:portail_subscription_list, subscriptions: [
        build(:portail_subscription, data_stream_code: "CERTDC"),
        build(:portail_subscription, id: "sub-2", data_stream_code: "CERTDC"),
        build(:portail_subscription, id: "sub-3", data_stream_code: "AEC"),
        build(:portail_subscription, id: "sub-4", data_stream_code: "DEMO_API", access_mode: "api"),
        build(:portail_subscription, id: "sub-5", data_stream_code: "DEMO_DORMANT", read_package: false)
      ])

      expect(list.portal_data_stream_codes).to contain_exactly("CERTDC", "AEC")
    end

    it "is empty without any subscription" do
      expect(build(:portail_subscription_list, subscriptions: []).portal_data_stream_codes).to eq([])
    end
  end

  describe "#data_stream_names" do
    # Tous les abonnements nomment, quel que soit leur canal : un intitulé ne confère aucun
    # droit. Un flux sans intitulé n'a pas d'entrée, le repli sur le code appartient à l'écran.
    it "projects the name of every named data stream, by code" do
      list = build(:portail_subscription_list, subscriptions: [
        build(:portail_subscription, data_stream_code: "CERTDC", data_stream_name: "Certificat de décès électronique"),
        build(:portail_subscription, id: "sub-2", data_stream_code: "AEC", data_stream_name: "Actes d'état civil", access_mode: "api"),
        build(:portail_subscription, id: "sub-3", data_stream_code: "DEMO", data_stream_name: nil)
      ])

      expect(list.data_stream_names).to eq({"CERTDC" => "Certificat de décès électronique", "AEC" => "Actes d'état civil"})
    end

    it "is empty without any subscription" do
      expect(build(:portail_subscription_list, subscriptions: []).data_stream_names).to eq({})
    end
  end

  describe "#data_stream_codes" do
    # Tout abonnement compte, quel que soit son canal ou son état : il rend cohérente une
    # habilitation sur son flux. Un doublon ne donne le code qu'une fois.
    it "projects the distinct data streams the organisation subscribes to" do
      list = build(:portail_subscription_list, subscriptions: [
        build(:portail_subscription, data_stream_code: "CERTDC"),
        build(:portail_subscription, id: "sub-2", data_stream_code: "CERTDC"),
        build(:portail_subscription, id: "sub-3", data_stream_code: "DEMO_API", access_mode: "api"),
        build(:portail_subscription, id: "sub-4", data_stream_code: "DEMO_DORMANT", read_package: false)
      ])

      expect(list.data_stream_codes).to contain_exactly("CERTDC", "DEMO_API", "DEMO_DORMANT")
    end
  end

  describe "#grantable_data_stream_codes" do
    # Tout canal sauf l'API, quel que soit l'état : l'administrateur local peut habiliter à l'avance, y compris
    # avant que le canal soit choisi. Un flux par l'API n'a pas de dossiers au portail. Un doublon ne donne le
    # code qu'une fois.
    it "projects the distinct data streams not subscribed through the API, whatever their state" do
      list = build(:portail_subscription_list, subscriptions: [
        build(:portail_subscription, data_stream_code: "CERTDC"),
        build(:portail_subscription, id: "sub-2", data_stream_code: "CERTDC"),
        build(:portail_subscription, id: "sub-3", data_stream_code: "DEMO_DORMANT", read_package: false),
        build(:portail_subscription, id: "sub-4", data_stream_code: "DEMO_API", access_mode: "api"),
        build(:portail_subscription, id: "sub-5", data_stream_code: "DEMO_SANS_CANAL", access_mode: nil, read_package: false)
      ])

      expect(list.grantable_data_stream_codes).to contain_exactly("CERTDC", "DEMO_DORMANT", "DEMO_SANS_CANAL")
    end
  end

  describe "#api_only_data_stream_codes" do
    # Abonnés, mais seulement par l'API : une habilitation sur ces flux n'ouvre aucun télédossier au portail.
    # Un abonnement au portail ou sans canal encore choisi au même flux suffit à ne pas le compter.
    it "projects the distinct data streams subscribed through the API only" do
      list = build(:portail_subscription_list, subscriptions: [
        build(:portail_subscription, data_stream_code: "CERTDC"),
        build(:portail_subscription, id: "sub-2", data_stream_code: "DEMO_API", access_mode: "api"),
        build(:portail_subscription, id: "sub-3", data_stream_code: "DEMO_API", access_mode: "api", read_package: false),
        build(:portail_subscription, id: "sub-4", data_stream_code: "MIXTE", access_mode: "api"),
        build(:portail_subscription, id: "sub-5", data_stream_code: "MIXTE"),
        build(:portail_subscription, id: "sub-6", data_stream_code: "BASCULE", access_mode: "api"),
        build(:portail_subscription, id: "sub-7", data_stream_code: "BASCULE", access_mode: nil, read_package: false)
      ])

      expect(list.api_only_data_stream_codes).to eq(["DEMO_API"])
    end
  end

  describe "#grantable_subscriptions" do
    # Ce que l'ajout d'un agent propose : un abonnement hors API par flux, dans l'ordre de lecture. D'un flux en
    # doublon, celui en vigueur s'il y en a un, sinon celui au portail, dont le canal est déjà choisi.
    it "keeps one subscription outside the API per data stream, in reading order, the one in force, then through the portal" do
      list = build(:portail_subscription_list, subscriptions: [
        build(:portail_subscription, id: "sub-1", data_stream_code: "DEMO", data_stream_name: nil),
        build(:portail_subscription, id: "sub-2", data_stream_code: "AEC", data_stream_name: "État civil", access_mode: "api"),
        build(:portail_subscription, id: "sub-3", data_stream_code: "CERTDC", data_stream_name: "certificat de décès", read_package: false),
        build(:portail_subscription, id: "sub-4", data_stream_code: "CERTDC", data_stream_name: "certificat de décès"),
        build(:portail_subscription, id: "sub-5", data_stream_code: "RECENSEMENT", data_stream_name: "Recensement", access_mode: nil, read_package: false),
        build(:portail_subscription, id: "sub-6", data_stream_code: "RECENSEMENT", data_stream_name: "Recensement", read_package: false),
        build(:portail_subscription, id: "sub-7", data_stream_code: "NOUVEAU", data_stream_name: "Nouveau flux", access_mode: nil, read_package: false)
      ])

      expect(list.grantable_subscriptions.map(&:id)).to eq(["sub-4", "sub-1", "sub-7", "sub-6"])
    end

    it "is empty without any subscription" do
      expect(build(:portail_subscription_list, subscriptions: []).grantable_subscriptions).to eq([])
    end
  end

  describe "#by_data_stream_name" do
    # Lue par un humain : l'intitulé décide, le code le remplace quand il manque, et un accent
    # ou une majuscule ne renvoie pas une démarche en fin de liste.
    it "orders the subscriptions by data stream name, the code standing in for a missing one" do
      etat_civil = build(:portail_subscription, data_stream_code: "AEC", data_stream_name: "État civil")
      deces = build(:portail_subscription, id: "sub-2", data_stream_code: "CERTDC", data_stream_name: "certificat de décès")
      unnamed = build(:portail_subscription, id: "sub-3", data_stream_code: "DEMO", data_stream_name: nil)
      list = build(:portail_subscription_list, subscriptions: [unnamed, etat_civil, deces])

      expect(list.by_data_stream_name).to eq([deces, unnamed, etat_civil])
    end
  end
end
