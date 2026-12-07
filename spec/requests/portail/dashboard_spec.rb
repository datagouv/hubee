# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Portail::Dashboard", type: :request do
  describe "GET /" do
    it "shows the home page to a signed-out visitor" do
      get "/"

      expect(response).to have_http_status(:success)
    end

    # Les télédossiers demandent une connexion : le lien ramènerait le visiteur sur cet accueil.
    it "offers no deliveries entry in the navigation to a signed-out visitor" do
      get "/"

      expect(Capybara.string(response.body)).to have_no_css("nav.fr-nav a[href='#{teledossiers_path}']")
    end

    # Un membre a toujours une habilitation : sa porte d'entrée est la liste, sans rien lire en amont.
    it "sends a signed-in member to their deliveries without reading the subscriptions" do
      sign_in_member
      expect(Portail::HubAPI::Subscriptions).not_to receive(:fetch)

      get "/"

      expect(response).to redirect_to(teledossiers_path)
    end

    # Sa structure ne reçoit rien par le portail : la liste ne lui montrerait rien, les abonnements disent
    # pourquoi et où agir.
    it "sends a local administrator whose organisation receives nothing through the portal to the subscriptions" do
      sign_in_local_administrator
      allow(Portail::HubAPI::Subscriptions).to receive(:list).and_return(build(:portail_subscription_list, subscriptions: [
        build(:portail_subscription, data_stream_code: "DEMO_API", access_mode: "api"),
        build(:portail_subscription, id: "sub-2", data_stream_code: "DEMO_INACTIF", read_package: false)
      ]))

      get "/"

      expect(response).to redirect_to(abonnements_path)
    end

    it "sends a local administrator with an active portal subscription to the deliveries" do
      sign_in_local_administrator
      stub_organisation_subscriptions

      get "/"

      expect(response).to redirect_to(teledossiers_path)
    end

    # Rien de vérifié : la porte d'entrée habituelle, qui dira elle-même la panne.
    it "sends a local administrator to the deliveries when the subscriptions cannot be read" do
      sign_in_local_administrator
      expect(Portail::HubAPI::Subscriptions).to receive(:fetch).and_return(nil)

      get "/"

      expect(response).to redirect_to(teledossiers_path)
    end
  end
end
