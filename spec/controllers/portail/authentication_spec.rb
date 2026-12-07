# frozen_string_literal: true

require "rails_helper"

# Un contrôleur anonyme, local à ce fichier : le garde s'éprouve sur un vrai cycle de requête,
# sans dépendre d'une page réelle ni de ce qu'elle fait une fois l'agent entré.
RSpec.describe Portail::BaseController, type: :controller do
  controller do
    # Seule l'authentification est l'objet ici ; l'autorisation a son propre spec.
    skip_after_action :verify_authorized, :verify_policy_scoped

    def index
      head :ok
    end

    def create
      head :ok
    end
  end

  def sign_in(created_at: Time.current, updated_at: Time.current, membership: create(:membership))
    provider_session = create(:provider_session, membership:,
      created_at:, updated_at:)
    session[:provider_session_id] = provider_session.id
  end

  describe "the guard" do
    # La requête est mémorisée avec sa chaîne de paramètres : sans elle, l'agent
    # reviendrait sur la page en ayant perdu son filtre ou sa pagination.
    it "turns an anonymous visitor away and remembers where they were going" do
      get :index, params: {filtre: "actif"}

      expect(response).to redirect_to(root_path)
      expect(session[:return_to]).to eq("/portail/base?filtre=actif")
    end

    it "lets an authenticated agent through" do
      sign_in

      get :index

      expect(response).to have_http_status(:ok)
      expect(session[:return_to]).to be_nil
    end

    # Rejouer un POST après une reconnexion n'aurait pas de sens, et mémoriser sa cible
    # laisserait croire le contraire.
    it "does not remember a non-GET destination" do
      post :create

      expect(response).to redirect_to(root_path)
      expect(session[:return_to]).to be_nil
    end
  end

  describe "session expiry" do
    # Le message lui-même se vérifie là où l'agent le lit, une fois la redirection suivie
    # (spec/requests) : ici, `flash[:alert]` passerait au vert même posé en flash.now.
    it "closes a session left idle" do
      sign_in(updated_at: 31.minutes.ago)

      get :index

      expect(response).to redirect_to(root_path)
      expect(session[:provider_session_id]).to be_nil
    end

    it "closes a session that reached its absolute lifetime, however active" do
      sign_in(created_at: 13.hours.ago)

      get :index

      expect(response).to redirect_to(root_path)
      expect(session[:provider_session_id]).to be_nil
    end

    # L'enregistrement disparaît avec la session : il ne doit pas figurer dans un
    # inventaire des sessions ouvertes.
    it "destroys the record of the session it closes" do
      sign_in(updated_at: 31.minutes.ago)

      expect { get :index }.to change(ProviderSession, :count).by(-1)
    end

    # Désactiver un rattachement ferme l'accès dès la requête suivante, comme le retirer.
    it "closes the session of a membership deactivated since it opened" do
      membership = create(:membership)
      sign_in(membership:)
      membership.update!(active: false)

      expect { get :index }.to change(ProviderSession, :count).by(-1)
      expect(response).to redirect_to(root_path)
      expect(session[:provider_session_id]).to be_nil
    end

    # Une écriture par requête serait inutilement coûteuse.
    it "does not touch the record more than once a minute" do
      sign_in(updated_at: 10.seconds.ago)

      expect { get :index }.not_to change { ProviderSession.last.updated_at }
    end
  end

  # Le contexte évite d'élargir la signature de toute la chaîne : aucun interactor ne reçoit
  # l'IP, et elle arrive quand même dans la trace.
  describe "the event context" do
    it "carries what identifies the request" do
      request.headers["User-Agent"] = "Firefox"
      expect(Rails.event).to receive(:set_context) do |context|
        expect(context).to include(:ip_address, :request_id)
        expect(context[:user_agent]).to eq("Firefox")
      end

      get :index
    end
  end

  describe ".allow_unauthenticated_access" do
    def callback_declared?(controller_class, filter)
      controller_class._process_action_callbacks.any? { |callback| callback.filter == filter }
    end

    # Ces trois-là doivent rester joignables sans session, sous peine de boucle sur
    # l'accueil ou de page d'erreur transformée en redirection.
    it "is declared by every controller that must stay reachable" do
      expect(callback_declared?(Portail::DashboardController, :require_authentication)).to be(false)
      expect(callback_declared?(Portail::ErrorsController, :require_authentication)).to be(false)
      expect(callback_declared?(Portail::SessionsController, :require_authentication)).to be(false)
    end

    it "leaves the guard on a controller reserved to agents" do
      expect(callback_declared?(Portail::DeliveriesController, :require_authentication)).to be(true)
    end
  end
end
