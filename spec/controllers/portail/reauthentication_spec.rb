# frozen_string_literal: true

require "rails_helper"

# Un contrôleur anonyme, local à ce fichier : le garde s'éprouve sur un vrai cycle de requête, sans
# dépendre d'une page réelle.
RSpec.describe Portail::BaseController, type: :controller do
  # La page relais du départ vers ProConnect se lit dans la réponse.
  render_views

  controller do
    skip_after_action :verify_authorized, :verify_policy_scoped

    requires_reauthentication :export, only: :index,
      subject: -> { params[:id] }, return_to: -> { "/exports/#{params[:id]}" }
    # L'ouverture d'un formulaire : la preuve doit encore laisser le temps de le remplir.
    requires_reauthentication :export, only: :update, margin: 5.minutes,
      subject: -> { params[:id] }, return_to: -> { "/exports/#{params[:id]}" }
    requires_reauthentication :credentials, only: :create,
      subject: -> { params[:id] }, return_to: -> { "/abonnements/#{params[:id]}" }
    # Un formulaire très sensible : le garde vérifie, l'action consomme une fois la saisie valide.
    requires_reauthentication :credentials, only: :edit, consume: false,
      subject: -> { params[:id] }, return_to: -> { "/abonnements/#{params[:id]}/modifier" }
    requires_reauthentication :unclassed, only: :destroy,
      subject: -> { params[:id] }, return_to: -> { "/" }

    def index = head(:ok)

    def create = head(:ok)

    def update = head(:ok)

    def destroy = head(:ok)

    # Deux consommations de suite, comme deux envois simultanés : la seconde perd.
    def edit
      render(plain: "#{consume_reauthentication!(:credentials, params[:id])} #{consume_reauthentication!(:credentials, params[:id])}")
    end

    # Ce qu'une page lirait pour proposer l'action.
    def show
      status = reauthentication_status(:credentials, params[:id])
      render(plain: "#{status.unlocked?} #{status.unlocked_until}")
    end

    # Ce que lirait la page d'un formulaire, avec la même marge que son ouverture.
    def new
      status = reauthentication_status(:export, params[:id], margin: 5.minutes)
      render(plain: "#{status.unlocked?} #{status.unlocked_until}")
    end
  end

  let(:provider_session) { create(:provider_session) }
  let(:logout_url) { "https://proconnect.test/api/v2/session/end?id_token_hint=x" }

  # Une action fictive, classée le temps des exemples : le garde s'éprouve sans dépendre d'une page.
  before do
    stub_const("Portail::Access::Reauthentication::ACTIONS", {
      export: Portail::Access::Reauthentication::Action.new(level: :sensitive, window: 15.minutes),
      credentials: Portail::Access::Reauthentication::Action.new(level: :very_sensitive, window: 5.minutes)
    })
    freeze_time
    session[:provider_session_id] = provider_session.id
  end

  def prove(purpose)
    Portail::Access::Reauthentication.record!(provider_session, purpose:, id_token: "fresh-id-token",
      acr: "eidas1-mfa", amr: ["mfa"])
  end

  def expect_logout
    expect(Portail::ProConnect::Client).to receive(:reauthentication_logout_url)
      .with(id_token: provider_session.provider_id_token).and_return(logout_url)
  end

  # La preuve est datée plutôt que l'horloge avancée : au-delà de 30 minutes, la session elle-même
  # expirerait par inactivité. La preuve d'une action sensible vaut 15 minutes.
  it "lets a sensitive action through after a recent reauthentication" do
    prove("credentials:42")
    provider_session.update_column(:reauthenticated_at, 14.minutes.ago)

    get :index, params: {id: "7"}

    expect(response).to have_http_status(:ok)
  end

  it "departs for a reauthentication when a sensitive action has no proof of less than 15 minutes" do
    prove("credentials:42")
    provider_session.update_column(:reauthenticated_at, 16.minutes.ago)
    expect_logout

    get :index, params: {id: "7"}

    expect(response).to relay_to_proconnect(logout_url, heading: "Vérification de votre identité")
  end

  it "departs for a reauthentication when the proof expires within the margin" do
    prove("credentials:42")
    provider_session.update_column(:reauthenticated_at, 11.minutes.ago)
    expect_logout

    patch :update, params: {id: "7"}

    expect(response).to relay_to_proconnect(logout_url, heading: "Vérification de votre identité")
  end

  it "lets the action through with a proof outside the margin" do
    prove("credentials:42")
    provider_session.update_column(:reauthenticated_at, 10.minutes.ago)

    patch :update, params: {id: "7"}

    expect(response).to have_http_status(:ok)
  end

  it "lets a very sensitive action through once, then departs for a reauthentication" do
    prove("credentials:42")

    post :create, params: {id: "42"}
    expect(response).to have_http_status(:ok)

    expect_logout
    post :create, params: {id: "42"}
    expect(response).to relay_to_proconnect(logout_url, heading: "Vérification de votre identité")
  end

  # Le garde vérifie sans consommer : l'action consomme elle-même, une seule fois.
  it "lets a very sensitive action guarded without consuming through, the proof left to the action" do
    prove("credentials:42")

    get :edit, params: {id: "42"}

    expect(response).to have_http_status(:ok)
    expect(response.body).to eq("true false")
  end

  it "departs for a reauthentication when an action guarded without consuming has no proof for its subject" do
    prove("credentials:41")
    expect_logout

    get :edit, params: {id: "42"}

    expect(response).to relay_to_proconnect(logout_url, heading: "Vérification de votre identité")
    expect(session[:reauthentication]).to include("purpose" => "credentials:42", "return_to" => "/abonnements/42/modifier")
  end

  it "departs for a reauthentication when the proof of an action guarded without consuming is already used" do
    prove("credentials:42")
    Portail::Access::Reauthentication.consume!(provider_session, action: :credentials, subject_id: "42")
    expect_logout

    get :edit, params: {id: "42"}

    expect(response).to relay_to_proconnect(logout_url, heading: "Vérification de votre identité")
  end

  it "does not let a very sensitive action through on a proof for another subject" do
    prove("credentials:41")
    expect_logout

    post :create, params: {id: "42"}

    expect(response).to relay_to_proconnect(logout_url, heading: "Vérification de votre identité")
    expect(provider_session.reload.reauthentication_consumed_at).to be_nil
  end

  # Tout ce que la suite du parcours relit vient de la requête interceptée, rien du navigateur.
  it "remembers the intercepted action, with its purpose and the way back" do
    expect_logout

    post :create, params: {id: "42"}

    expect(session[:reauthentication]).to eq("action" => "credentials",
      "purpose" => "credentials:42", "return_to" => "/abonnements/42",
      "provider_session_id" => provider_session.id, "started_at" => Time.current.to_i)
  end

  # Rien n'a été fermé : l'agent reste connecté et retrouve sa page.
  it "brings the agent back when ProConnect cannot be reached" do
    expect(Portail::ProConnect::Client).to receive(:reauthentication_logout_url)
      .and_raise(Portail::ProConnect::Client::Unavailable)

    post :create, params: {id: "42"}

    expect(response).to redirect_to("/abonnements/42")
    expect(flash[:alert]).to eq("La vérification de votre identité n'a pas abouti. Réessayez.")
    expect(session[:reauthentication]).to be_nil
  end

  # Une action gardée sans être classée n'a pas de niveau : elle échoue plutôt que de passer.
  it "fails on an action that is not classed" do
    expect { delete :destroy, params: {id: "42"} }.to raise_error(ArgumentError, /unclassed/)
  end

  # Sans rien consommer : la page ne fait que dire où en est l'agent.
  it "tells a page until when an action is unlocked on a subject, without consuming the proof" do
    prove("credentials:42")

    get :show, params: {id: "42"}
    expect(response.body).to eq("true #{5.minutes.from_now}")

    get :show, params: {id: "41"}
    expect(response.body).to eq("false ")
    expect(provider_session.reload.reauthentication_consumed_at).to be_nil
  end

  # La page ne propose le formulaire que s'il reste le temps de le remplir ; l'échéance est la vraie.
  it "tells a page that a sensitive action is locked when its proof expires within the margin" do
    prove("credentials:42")
    provider_session.update_column(:reauthenticated_at, 10.minutes.ago)

    get :new, params: {id: "7"}
    expect(response.body).to eq("true #{5.minutes.from_now}")

    provider_session.update_column(:reauthenticated_at, 11.minutes.ago)
    get :new, params: {id: "7"}
    expect(response.body).to eq("false ")
  end
end
