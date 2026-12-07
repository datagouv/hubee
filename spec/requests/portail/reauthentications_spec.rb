# frozen_string_literal: true

require "rails_helper"

module Portail
  # Deux actions propres à ce fichier, gardées comme la consultation des identifiants et l'ajout d'un
  # agent : le mécanisme s'éprouve de bout en bout sans dépendre de leurs pages.
  class ReauthenticationProbesController < Portail::BaseController
    skip_after_action :verify_authorized

    requires_reauthentication :credentials, only: :create,
      subject: -> { params[:id] }, return_to: -> { "/abonnements/#{params[:id]}" }
    requires_reauthentication :agent_addition, only: :update,
      subject: -> { params[:id] }, return_to: -> { "/agents/nouveau" }

    def create = head(:ok)

    def update = head(:ok)
  end
end

# La réauthentification d'un agent déjà connecté : une déconnexion ProConnect, puis une connexion
# relancée par le portail. ProConnect est simulé à sa frontière, Portail::ProConnect::Client.
#
# Toutes les réponses de ce parcours sont des redirections : `redirect_to` vérifie déjà le statut 3xx,
# `have_http_status` n'y ajouterait rien.
RSpec.describe "Portail::Reauthentications", type: :request do
  let(:subject_id) { "550e8400-e29b-41d4-a716-446655440000" }
  let(:probe_path) { "/test/sonde/#{subject_id}" }
  let(:sensitive_probe_path) { "/test/sonde-sensible/#{subject_id}" }
  let(:purpose) { Portail::Access::Reauthentication.purpose(:credentials, subject_id) }
  let(:return_to) { "/abonnements/#{subject_id}" }

  # Ajoutée aux routes de l'application le temps d'un exemple, puis retirée.
  around do |example|
    Rails.application.routes.disable_clear_and_finalize = true
    Rails.application.routes.draw do
      post "test/sonde/:id", to: "portail/reauthentication_probes#create"
      post "test/sonde-sensible/:id", to: "portail/reauthentication_probes#update"
    end
    example.run
  ensure
    Rails.application.routes.disable_clear_and_finalize = false
    Rails.application.reload_routes!
  end

  def start_reauthentication
    expect(Portail::ProConnect::Client).to receive(:reauthentication_logout_url)
      .and_return("https://proconnect.test/api/v2/session/end?id_token_hint=x")
    post probe_path
  end

  def proconnect_authorization
    Portail::ProConnect::Client::Authorization.new(url: "https://proconnect.test/api/v2/authorize",
      state: ProConnectTestHelper::STATE, nonce: ProConnectTestHelper::NONCE)
  end

  describe "a very sensitive action without proof" do
    it "logs the agent out of ProConnect, towards the reauthentication address" do
      sign_in_local_administrator
      id_token = ProviderSession.granted.sole.provider_id_token

      expect(Portail::ProConnect::Client).to receive(:reauthentication_logout_url).with(id_token:)
        .and_return("https://proconnect.test/api/v2/session/end?id_token_hint=x")
      post probe_path

      expect(response).to relay_to_proconnect("https://proconnect.test/api/v2/session/end?id_token_hint=x", heading: "Vérification de votre identité")
      expect(session[:reauthentication]).to include("purpose" => purpose, "return_to" => return_to)
    end

    it "turns a signed-out visitor away" do
      expect(Portail::ProConnect::Client).not_to receive(:reauthentication_logout_url)

      post probe_path

      expect(response).to redirect_to(root_path)
      expect(session[:reauthentication]).to be_nil
    end
  end

  describe "GET /connexion/proconnect/reauthentification" do
    it "departs for ProConnect on the way back from logout, demanding a verified identity, with hints" do
      agent = sign_in_member
      start_reauthentication

      expect(Portail::ProConnect::Client).to receive(:authorization)
        .with(essential_acr: %w[eidas1-mfa eidas2 eidas3], login_hint: agent.email,
          siret_hint: ProConnectTestHelper::TEST_SIRET)
        .and_return(proconnect_authorization)
      get reauthentication_start_path

      expect(response).to relay_to_proconnect("https://proconnect.test/api/v2/authorize", heading: "Vérification de votre identité")
      expect(session[:proconnect_state]).to eq(ProConnectTestHelper::STATE)
      expect(session[:proconnect_nonce]).to eq(ProConnectTestHelper::NONCE)
      # Seule la connexion lancée ici conclura la réauthentification.
      expect(session[:reauthentication]["state"]).to eq(ProConnectTestHelper::STATE)
    end

    it "demands the same verified identity of a local administrator" do
      agent = sign_in_local_administrator
      start_reauthentication

      expect(Portail::ProConnect::Client).to receive(:authorization)
        .with(essential_acr: %w[eidas1-mfa eidas2 eidas3], login_hint: agent.email,
          siret_hint: ProConnectTestHelper::TEST_SIRET)
        .and_return(proconnect_authorization)
      get reauthentication_start_path

      expect(response).to relay_to_proconnect("https://proconnect.test/api/v2/authorize", heading: "Vérification de votre identité")
    end

    # Le même niveau qu'à la connexion : l'ajout d'un agent n'exige pas d'identité vérifiée.
    it "departs for ProConnect demanding a second factor for a sensitive action" do
      agent = sign_in_member
      expect(Portail::ProConnect::Client).to receive(:reauthentication_logout_url)
        .and_return("https://proconnect.test/api/v2/session/end?id_token_hint=x")
      post sensitive_probe_path

      expect(Portail::ProConnect::Client).to receive(:authorization)
        .with(essential_acr: %w[eidas0-mfa eidas1-mfa eidas2 eidas3], login_hint: agent.email,
          siret_hint: ProConnectTestHelper::TEST_SIRET)
        .and_return(proconnect_authorization)
      get reauthentication_start_path

      expect(response).to relay_to_proconnect("https://proconnect.test/api/v2/authorize", heading: "Vérification de votre identité")
      expect(session[:reauthentication]).to include("action" => "agent_addition",
        "state" => ProConnectTestHelper::STATE)
    end

    it "goes home on a logout return with no reauthentication pending" do
      sign_in_local_administrator

      expect(Portail::ProConnect::Client).not_to receive(:authorization)
      get reauthentication_start_path

      expect(response).to redirect_to(root_path)
    end

    # Rien n'a été fermé côté portail : l'agent retrouve sa page, le parcours est abandonné.
    it "brings the agent back to the page when ProConnect cannot be reached on the way back from logout" do
      sign_in_local_administrator
      start_reauthentication
      expect(Portail::ProConnect::Client).to receive(:authorization).and_raise(Portail::ProConnect::Client::Unavailable)

      get reauthentication_start_path

      expect(response).to redirect_to(return_to)
      expect(flash[:alert]).to eq("La vérification de votre identité n'a pas abouti. Réessayez.")
      expect(session[:reauthentication]).to be_nil
    end

    it "goes home on a logout return whose reauthentication is older than 10 minutes" do
      sign_in_local_administrator
      start_reauthentication
      ProviderSession.granted.sole.touch
      travel 11.minutes
      # La session elle-même reste ouverte : seule l'attente du parcours a expiré.
      ProviderSession.granted.sole.touch

      expect(Portail::ProConnect::Client).not_to receive(:authorization)
      get reauthentication_start_path

      expect(response).to redirect_to(root_path)
      expect(session[:reauthentication]).to be_nil
    end
  end

  # Le décor par défaut est le membre habilité : le cas standard du portail.
  describe "GET /connexion/proconnect/retour during a reauthentication" do
    let(:agent) { Agent.find_by!(provider_sub: "sub-membre") }

    before { sign_in_member }

    def granted_session = ProviderSession.granted.sole

    # Sans message : la page de retour dit elle-même jusqu'à quand le geste reste ouvert, et un message
    # de plus le répétait.
    it "returns to the page with a proof, without a flash, and keeps the session" do
      freeze_time
      mock_proconnect(sub: agent.provider_sub, email: agent.email, acr: "eidas1-mfa", amr: ["mfa"])

      reauthenticate(from: probe_path)

      expect(response).to redirect_to(return_to)
      expect(flash[:notice]).to be_nil
      expect(granted_session).to have_attributes(id: session[:provider_session_id], reauthenticated_for: purpose,
        reauthenticated_at: Time.current, provider_id_token: "test-id-token")
      expect(AccessDecision.last).to have_attributes(outcome: "granted", kind: "reauthentication")
      expect(session[:reauthentication]).to be_nil
    end

    # L'agent reprend l'action d'où il était parti : la preuve la laisse passer, une fois.
    it "lets the intercepted action through once the identity is verified" do
      mock_proconnect(sub: agent.provider_sub, email: agent.email, acr: "eidas1-mfa")
      reauthenticate(from: probe_path)

      post probe_path

      expect(response).to have_http_status(:ok)
    end

    # Le scénario du collègue sur le poste : il ne peut entrer qu'avec son propre compte.
    it "closes the session when another agent comes back" do
      colleague = create(:agent, provider_sub: "sub-collegue", email: "collegue@example.gouv.fr")
      create(:membership, agent: colleague, organization_link: OrganizationLink.sole)
      mock_proconnect(sub: colleague.provider_sub, email: colleague.email, acr: "eidas1-mfa")

      reauthenticate(from: probe_path)

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("Le compte utilisé pour vérifier votre identité n'est pas celui de votre " \
        "session : par sécurité, votre session a été fermée.")
      expect(ProviderSession.granted).to be_empty
      expect(AccessDecision.last).to have_attributes(outcome: "denied", kind: "reauthentication",
        reason: "reauthentication_mismatch", email: "collegue@example.gouv.fr", provider_sub: "sub-collegue",
        agent_id: agent.id)
      follow_redirect!
      expect(response).to have_http_status(:ok)
      expect(Capybara.string(response.body)).to have_button("S'identifier avec ProConnect")
    end

    # Le contournement de la déconnexion : la connexion relancée réutilise la session ProConnect de
    # l'agent, sans aucune saisie. Le même `sid` en témoigne.
    it "closes the session when ProConnect reused the session of the sign-in" do
      mock_proconnect(sub: agent.provider_sub, email: agent.email, acr: "eidas1-mfa", sid: granted_session.provider_sid)

      reauthenticate(from: probe_path)

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("Votre identité n'a pas pu être vérifiée : la déconnexion de ProConnect " \
        "n'a pas eu lieu. Par sécurité, votre session a été fermée.")
      expect(ProviderSession.granted).to be_empty
      expect(AccessDecision.last).to have_attributes(outcome: "denied", kind: "reauthentication",
        reason: "reauthentication_without_logout", agent_id: agent.id)
    end

    # Une session sans `sid` rangé ne peut pas prouver la déconnexion. L'agent se reconnecte, sans que
    # rien ne le désigne comme suspect.
    it "closes the session, asking to sign in again, when it is too old to prove the logout" do
      granted_session.update_column(:provider_sid, nil)
      mock_proconnect(sub: agent.provider_sub, email: agent.email, acr: "eidas1-mfa")

      reauthenticate(from: probe_path)

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("Votre session ne permet pas de vérifier votre identité. Reconnectez-vous, " \
        "puis réessayez.")
      expect(ProviderSession.granted).to be_empty
      expect(AccessDecision.last).to have_attributes(outcome: "denied", kind: "reauthentication",
        reason: "reauthentication_unprovable", agent_id: agent.id)
    end

    it "closes the session when someone unknown to the portal comes back" do
      mock_proconnect(sub: "sub-inconnu", email: "inconnu@example.gouv.fr", acr: "eidas1-mfa")

      reauthenticate(from: probe_path)

      expect(response).to redirect_to(root_path)
      expect(ProviderSession.granted).to be_empty
      expect(AccessDecision.last.reason).to eq("reauthentication_mismatch")
    end

    it "closes the session when the agent comes back under another organisation" do
      mock_proconnect(sub: agent.provider_sub, email: agent.email, acr: "eidas1-mfa", siret: "11111111100000")

      reauthenticate(from: probe_path)

      expect(response).to redirect_to(root_path)
      expect(ProviderSession.granted).to be_empty
      expect(AccessDecision.last.reason).to eq("reauthentication_mismatch")
    end

    it "keeps the session when ProConnect returns an error" do
      reauthenticate(from: probe_path, params: {error: "access_denied"})

      expect(response).to redirect_to(return_to)
      expect(flash[:alert]).to eq("La vérification de votre identité n'a pas abouti. Réessayez.")
      expect(granted_session).to have_attributes(id: session[:provider_session_id], reauthenticated_at: nil)
      expect(AccessDecision.last).to have_attributes(outcome: "denied", kind: "reauthentication",
        reason: "reauthentication_aborted", agent_id: agent.id)
    end

    # Un retour qui ne porte pas le `state` de la connexion lancée au retour de déconnexion n'est
    # pas celui de la réauthentification : il suit le parcours ordinaire, qui le refuse.
    it "keeps the session and grants nothing on an invalid state" do
      reauthenticate(from: probe_path, params: {state: "forged-state"})

      expect(response).to redirect_to(auth_failure_path)
      expect(granted_session).to have_attributes(id: session[:provider_session_id], reauthenticated_at: nil)
    end

    # Le chemin le plus court pour qui voudrait éviter la déconnexion : lancer une connexion
    # ordinaire pendant qu'une réauthentification attend. Elle ne prouve rien.
    it "does not take an authorization it did not launch as a reauthentication" do
      start_reauthentication
      mock_proconnect(sub: agent.provider_sub, email: agent.email, acr: "eidas1-mfa")

      proconnect_callback

      expect(response).to redirect_to(root_path)
      expect(AccessDecision.last).to have_attributes(outcome: "granted", kind: "sign_in")
      expect(ProviderSession.granted.sole.reauthenticated_at).to be_nil
      expect(AccessDecision.where(kind: "reauthentication")).to be_empty
    end

    # Accepté à la connexion, eidas0-mfa ne vaut pas identité vérifiée.
    it "keeps the session and asks for a verified identity when the reauthentication comes back at eidas0-mfa" do
      mock_proconnect(sub: agent.provider_sub, email: agent.email, acr: "eidas0-mfa", amr: ["mfa"])

      reauthenticate(from: probe_path)

      expect(response).to redirect_to(return_to)
      expect(flash[:alert]).to eq("Consulter les identifiants exige une identité vérifiée. Recommencez et, si " \
        "ProConnect vous le propose, allez au bout de la vérification de votre identité avec FranceConnect.")
      expect(granted_session).to have_attributes(id: session[:provider_session_id], reauthenticated_at: nil)
      expect(AccessDecision.last).to have_attributes(outcome: "denied", kind: "reauthentication",
        reason: "identity_not_verified", acr: "eidas0-mfa", amr: ["mfa"], agent_id: agent.id)
    end

    # Un fournisseur qui impose sa propre MFA sans pouvoir l'attester en niveau.
    it "returns to the page with a proof when eidas1 comes back with a second factor attested by the method" do
      freeze_time
      mock_proconnect(sub: agent.provider_sub, email: agent.email, acr: "eidas1", amr: ["pwd", "mfa"])

      reauthenticate(from: probe_path)

      expect(response).to redirect_to(return_to)
      expect(granted_session).to have_attributes(reauthenticated_for: purpose, reauthenticated_at: Time.current)
      expect(AccessDecision.last).to have_attributes(outcome: "granted", kind: "reauthentication",
        acr: "eidas1", amr: ["pwd", "mfa"])
    end

    # Refusé avant même l'identité vérifiée, par le niveau accepté : l'agent lit la même consigne.
    it "keeps the session and asks for a verified identity when the reauthentication comes back at eidas0" do
      mock_proconnect(sub: agent.provider_sub, email: agent.email, acr: "eidas0", amr: ["pwd"])

      reauthenticate(from: probe_path)

      expect(response).to redirect_to(return_to)
      expect(flash[:alert]).to start_with("Consulter les identifiants exige une identité vérifiée.")
      expect(granted_session).to have_attributes(id: session[:provider_session_id], reauthenticated_at: nil)
      expect(AccessDecision.last).to have_attributes(outcome: "denied", kind: "reauthentication",
        reason: "insufficient_authentication_level", acr: "eidas0", amr: ["pwd"], agent_id: agent.id)
    end

    it "keeps the sign-in levels when the identity is not verified" do
      mock_proconnect(sub: agent.provider_sub, email: agent.email, acr: "eidas1", amr: ["pwd"])

      reauthenticate(from: probe_path)

      expect(response).to redirect_to(return_to)
      expect(granted_session).to have_attributes(reauthenticated_at: nil, provider_id_token: "test-id-token",
        acr: "eidas1-mfa", amr: ["mfa"])
      expect(AccessDecision.last).to have_attributes(kind: "reauthentication", reason: "identity_not_verified")
    end

    # eidas0 n'est pas un niveau accepté : le refus tombe avant l'identité vérifiée, même avec mfa.
    it "keeps the session and asks for a verified identity when the reauthentication comes back at eidas0 with mfa" do
      mock_proconnect(sub: agent.provider_sub, email: agent.email, acr: "eidas0", amr: ["mfa"])

      reauthenticate(from: probe_path)

      expect(response).to redirect_to(return_to)
      expect(flash[:alert]).to start_with("Consulter les identifiants exige une identité vérifiée.")
      expect(granted_session).to have_attributes(id: session[:provider_session_id], reauthenticated_at: nil)
      expect(AccessDecision.last).to have_attributes(outcome: "denied", kind: "reauthentication",
        reason: "insufficient_authentication_level", acr: "eidas0", amr: ["mfa"], agent_id: agent.id)
    end

    it "keeps the session when ProConnect cannot be reached on the way back" do
      expect(Portail::ProConnect::Client).to receive(:exchange).and_raise(Portail::ProConnect::Client::Unavailable)

      expect { reauthenticate(from: probe_path) }.not_to change(AccessDecision, :count)

      expect(response).to redirect_to(return_to)
      expect(granted_session.reauthenticated_at).to be_nil
    end

    # Un parcours oublié ne doit pas capter une connexion ordinaire faite plus tard.
    it "signs in as usual when an abandoned reauthentication has expired" do
      start_reauthentication
      travel 11.minutes
      granted_session.touch
      mock_proconnect(sub: agent.provider_sub, email: agent.email, acr: "eidas1-mfa")

      proconnect_callback

      expect(response).to redirect_to(root_path)
      expect(AccessDecision.last).to have_attributes(outcome: "granted", kind: "sign_in")
      expect(granted_session.reauthenticated_at).to be_nil
    end
  end

  # Le niveau sensible demande le second facteur, comme la connexion, et jamais l'identité vérifiée.
  describe "GET /connexion/proconnect/retour during a sensitive reauthentication" do
    let(:agent) { Agent.find_by!(provider_sub: "sub-membre") }
    let(:sensitive_purpose) { Portail::Access::Reauthentication.purpose(:agent_addition, subject_id) }

    before { sign_in_member }

    def granted_session = ProviderSession.granted.sole

    it "returns with a proof, and without a flash, when a sensitive reauthentication comes back at eidas0-mfa" do
      freeze_time
      mock_proconnect(sub: agent.provider_sub, email: agent.email, acr: "eidas0-mfa", amr: ["mfa"])

      reauthenticate(from: sensitive_probe_path)

      expect(response).to redirect_to("/agents/nouveau")
      expect(flash[:notice]).to be_nil
      expect(granted_session).to have_attributes(id: session[:provider_session_id],
        reauthenticated_for: sensitive_purpose, reauthenticated_at: Time.current, acr: "eidas0-mfa", amr: ["mfa"])
      expect(AccessDecision.last).to have_attributes(outcome: "granted", kind: "reauthentication", acr: "eidas0-mfa")
    end

    # eidas1 est accepté par le niveau : seul le second facteur, jugé ensuite, l'arrête.
    it "keeps the session and asks for a second factor when a sensitive reauthentication comes back at eidas1 without mfa" do
      mock_proconnect(sub: agent.provider_sub, email: agent.email, acr: "eidas1", amr: ["pwd"])

      reauthenticate(from: sensitive_probe_path)

      expect(response).to redirect_to("/agents/nouveau")
      expect(flash[:alert]).to eq("Ajouter un agent exige une connexion avec un second facteur. Recommencez en " \
        "le validant dans ProConnect.")
      expect(granted_session).to have_attributes(id: session[:provider_session_id], reauthenticated_at: nil,
        acr: "eidas1-mfa", amr: ["mfa"])
      expect(AccessDecision.last).to have_attributes(outcome: "denied", kind: "reauthentication",
        reason: "second_factor_required", acr: "eidas1", amr: ["pwd"], agent_id: agent.id)
    end

    # Le message des identifiants, qui parle d'identité vérifiée, ne s'affiche pas pour l'ajout.
    it "asks for a second factor when a sensitive reauthentication comes back at eidas0" do
      mock_proconnect(sub: agent.provider_sub, email: agent.email, acr: "eidas0", amr: ["mfa"])

      reauthenticate(from: sensitive_probe_path)

      expect(response).to redirect_to("/agents/nouveau")
      expect(flash[:alert]).to eq("Ajouter un agent exige une connexion avec un second facteur. Recommencez en " \
        "le validant dans ProConnect.")
      expect(granted_session.reauthenticated_at).to be_nil
      expect(AccessDecision.last).to have_attributes(outcome: "denied", kind: "reauthentication",
        reason: "insufficient_authentication_level", acr: "eidas0")
    end
  end
end
