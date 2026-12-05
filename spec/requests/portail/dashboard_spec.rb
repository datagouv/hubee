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

    it "sends a signed-in agent to their deliveries" do
      agent = create(:agent, provider_sub: "sub-connecte")
      sign_in_via_proconnect(agent: agent)

      get "/"

      expect(response).to redirect_to(teledossiers_path)
    end

    # Le rôle ne change pas la porte d'entrée, seulement le périmètre de la liste.
    it "sends a signed-in local administrator to the same deliveries entrance" do
      agent = create(:agent, provider_sub: "sub-admin-local")
      sign_in_via_proconnect(agent: agent)
      Membership.find_by!(agent: agent).update!(role: "local_administrator")

      get "/"

      expect(response).to redirect_to(teledossiers_path)
    end
  end
end
