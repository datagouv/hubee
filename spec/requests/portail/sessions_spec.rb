# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Portail::Sessions", type: :request do
  describe "GET /connexion/proconnect/retour" do
    context "when the agent is known to the portal" do
      it "opens a session and lands on the agent's deliveries" do
        agent = create(:agent, provider_sub: "sub-known")
        use_hub_api_fake_client

        sign_in_via_proconnect(agent: agent)

        expect(response).to redirect_to(root_path)
        follow_redirect!
        # La racine renvoie l'agent connecté sur ses télédossiers.
        expect(response).to redirect_to(teledossiers_path)
        follow_redirect!
        expect(response).to have_http_status(:success)
        expect(response.body).to include("Connecté en tant que")
      end

      # La connexion est datée à l'ouverture de session : la reprise par une requête suivante
      # ne la repousse pas.
      it "dates the sign-in, not the requests that follow it" do
        freeze_time
        agent = create(:agent, provider_sub: "sub-known")
        sign_in_via_proconnect(agent: agent)
        membership = Membership.find_by!(agent: agent)
        signed_in_at = Time.current

        travel 10.minutes
        get "/"

        expect(response).to redirect_to(teledossiers_path)
        expect(membership.reload.last_signed_in_at).to eq(signed_in_at)
      end
    end

    context "when the agent is authenticated but unknown to the portal" do
      it "refuses access, creates nothing, and explains the situation" do
        mock_proconnect(sub: "sub-unknown")

        expect {
          proconnect_callback
        }.not_to change(Agent, :count)

        expect(response).to redirect_to(denied_path)
        follow_redirect!
        expect(response).to have_http_status(:forbidden)
        expect(Capybara.string(response.body)).to have_text("Votre compte n'est pas reconnu")
        expect(Capybara.string(response.body)).to have_text("support@hubee.numerique.gouv.fr")
      end

      # Sa session ProConnect reste ouverte : sans cette issue, recliquer sur le bouton
      # le réauthentifierait à l'identique et il resterait bloqué sur cette page.
      it "shows the address used and offers to retry with another account" do
        mock_proconnect(sub: "sub-unknown", email: "alex@example.gouv.fr")

        proconnect_callback
        follow_redirect!

        page = Capybara.string(response.body)
        expect(page).to have_text("alex@example.gouv.fr")
        expect(page).to have_button("Essayer avec un autre compte")
        expect(page).to have_css("form[action='/logout'][data-turbo='false']")
      end
    end

    # Le niveau est contrôlé avant même de chercher l'agent : eidas0 sans second facteur est
    # refusé, quel que soit le compte présenté.
    context "when the authentication level is eidas0 without a second factor" do
      it "refuses access and explains why" do
        mock_proconnect(sub: "sub-unknown", acr: "eidas0", amr: ["pwd"])

        proconnect_callback
        follow_redirect!

        expect(response).to have_http_status(:forbidden)
        expect(Capybara.string(response.body)).to have_text("Votre connexion n'a pas atteint le niveau demandé")
      end
    end

    # Refus voulu, à l'inverse d'eidas1 + mfa : à revoir si le cas apparaît en production.
    context "when the authentication level is eidas0 with mfa in the amr" do
      it "refuses access for an insufficient level" do
        mock_proconnect(sub: "sub-unknown", acr: "eidas0", amr: ["pwd", "mfa"])

        proconnect_callback

        expect(response).to redirect_to(denied_path)
        expect(AccessDecision.last).to have_attributes(outcome: "denied",
          reason: "insufficient_authentication_level", acr: "eidas0", amr: ["pwd", "mfa"])
      end
    end

    context "when the agent is attached to another organisation" do
      # Sans nommer l'organisation, l'agent ne peut pas savoir laquelle il a présentée —
      # c'est le seul refus qu'il ne pouvait pas diagnostiquer seul.
      it "refuses access and names the organisation he came in with" do
        agent = create(:agent, provider_sub: "sub-known")
        create(:membership, agent:, organization_link: create(:organization_link))
        mock_proconnect(sub: "sub-known", email: agent.email, organization_label: "Commune de Clamart")

        proconnect_callback
        follow_redirect!

        expect(response).to have_http_status(:forbidden)
        expect(Capybara.string(response.body)).to have_text("Commune de Clamart")
      end

      # ProConnect ne garantit pas le libellé : le message doit rester lisible sans lui.
      it "falls back to a generic wording when ProConnect sent no label" do
        agent = create(:agent, provider_sub: "sub-known")
        create(:membership, agent:, organization_link: create(:organization_link))
        mock_proconnect(sub: "sub-known", email: agent.email, organization_label: nil)

        proconnect_callback
        follow_redirect!

        expect(response).to have_http_status(:forbidden)
        expect(Capybara.string(response.body)).to have_text("l'organisation que vous avez choisie")
      end
    end

    # Le refus d'un rattachement absent : l'agent n'apprend pas que son accès est désactivé, la trace
    # le dit au support.
    context "when the membership of the organisation is deactivated" do
      it "refuses access as if the agent were not attached, and records why" do
        agent = create(:agent, provider_sub: "sub-known")
        link = OrganizationLink.find_or_create_by!(siret: ProConnectTestHelper::TEST_SIRET, insee_code: "00001")
        create(:membership, agent:, organization_link: link, active: false)
        mock_proconnect(sub: "sub-known", email: agent.email, organization_label: "Commune de Clamart")

        expect { proconnect_callback }.not_to change(ProviderSession.granted, :count)

        expect(response).to redirect_to(denied_path)
        follow_redirect!
        expect(response).to have_http_status(:forbidden)
        expect(Capybara.string(response.body)).to have_text("Vous n'êtes pas autorisé au titre de cette organisation")
        expect(Capybara.string(response.body)).to have_text("Commune de Clamart")
        expect(AccessDecision.last).to have_attributes(outcome: "denied",
          reason: "deactivated_membership", agent_id: agent.id)
      end
    end

    context "when the sub is known but the email does not match" do
      it "refuses access and explains why" do
        create(:agent, provider_sub: "sub-known", email: "enrolled@example.gouv.fr")
        mock_proconnect(sub: "sub-known", email: "other@example.gouv.fr")

        proconnect_callback
        follow_redirect!

        expect(response).to have_http_status(:forbidden)
        expect(Capybara.string(response.body)).to have_text("ne correspond pas à votre compte")
      end
    end

    # ProConnect renvoie ses refus en paramètre. Les lire d'abord : enchaîner l'échange du
    # code échouerait plus loin sous un motif trompeur — les journaux parleraient de
    # décodage JWT là où il faudrait lire « accès refusé ».
    context "when ProConnect refuses in the callback parameters" do
      it "goes to the failure page without trying to exchange anything" do
        mock_proconnect_transport
        expect(Portail::ProConnect::Client).not_to receive(:exchange)
        depart_for_proconnect

        get "/connexion/proconnect/retour",
          params: {error: "access_denied", state: ProConnectTestHelper::STATE}

        expect(response).to redirect_to(auth_failure_path)
        expect(ProviderSession.count).to eq(0)
      end
    end

    # Le `state` lie la réponse à la demande qu'on a émise. Sans ce contrôle, un callback
    # fabriqué par un tiers ouvrirait une session dans le navigateur de l'agent.
    context "when the state does not match the one we sent" do
      it "refuses the callback without exchanging anything" do
        mock_proconnect_transport
        expect(Portail::ProConnect::Client).not_to receive(:exchange)
        depart_for_proconnect

        get "/connexion/proconnect/retour", params: {code: "test-code", state: "forged"}

        expect(response).to redirect_to(auth_failure_path)
        expect(ProviderSession.count).to eq(0)
      end

      # Un `state` ne vaut que pour un aller-retour : le rejouer doit échouer, sinon un
      # callback intercepté resterait utilisable.
      it "refuses a second callback carrying the same state" do
        agent = create(:agent, provider_sub: "sub-known")
        sign_in_via_proconnect(agent:)

        get "/connexion/proconnect/retour",
          params: {code: "test-code", state: ProConnectTestHelper::STATE}

        expect(response).to redirect_to(auth_failure_path)
      end
    end

    context "when token verification fails" do
      it "redirects to the failure page without opening a session" do
        mock_proconnect_transport(email: "a@b.fr")
        expect(Portail::ProConnect::TokenVerifier).to receive(:call)
          .and_raise(Portail::ProConnect::TokenVerifier::InvalidToken)

        proconnect_callback

        expect(response).to redirect_to(auth_failure_path)
      end
    end
  end

  # Un refus est une authentification ProConnect sans rattachement : elle est consignée
  # comme telle, et le cookie cesse de porter un jeton sur ce chemin aussi.
  describe "recording a refusal" do
    it "keeps the refused authentication as a record" do
      mock_proconnect(sub: "sub-unknown", email: "alex@example.gouv.fr")

      expect { proconnect_callback }.to change(ProviderSession.denied, :count).by(1)

      expect(ProviderSession.denied.last).to have_attributes(
        denial_reason: "unknown_agent", email: "alex@example.gouv.fr", membership: nil
      )
    end

    # Un refus pour niveau insuffisant qui ne dirait pas quel niveau a été atteint ne
    # consignerait pas son propre diagnostic.
    it "records how the agent authenticated, and at which level" do
      mock_proconnect(sub: "sub-unknown", amr: ["pwd"], acr: "eidas0")

      proconnect_callback

      expect(ProviderSession.denied.last).to have_attributes(
        denial_reason: "insufficient_authentication_level", amr: ["pwd"], acr: "eidas0"
      )
    end

    # Abandon implicite : l'agent ne clique pas sur « essayer avec un autre compte », il
    # retente simplement. La tentative précédente n'a plus lieu d'être conservée.
    it "discards the previous attempt when a new one begins" do
      mock_proconnect_transport(email: "alex@example.gouv.fr")
      expect(Portail::ProConnect::TokenVerifier).to receive(:call).twice
        .and_return(sub: "sub-unknown", amr: ["pwd"], acr: "eidas1")
      proconnect_callback

      expect { proconnect_callback }.not_to change(ProviderSession, :count)
    end

    # Sans adresse, la page de refus n'aurait rien à montrer. La page d'échec vaut mieux
    # qu'un 500 sur le chemin d'authentification.
    it "falls back to the failure page when ProConnect sent no address" do
      mock_proconnect(sub: "sub-unknown", email: nil)

      proconnect_callback

      expect(response).to redirect_to(auth_failure_path)
    end
  end

  # Le callback est joignable sans authentification et, au `state` valide, déclenche deux appels
  # sortants vers ProConnect. Sans limite, n'importe qui nous transforme en amplificateur à ses frais.
  describe "flooding the callback" do
    it "turns away a caller who hammers it" do
      mock_proconnect_transport(email: "a@b.fr")
      # Un jeton rejeté : chaque passage coûte le minimum et n'écrit rien.
      expect(Portail::ProConnect::TokenVerifier).to receive(:call).at_least(:once)
        .and_raise(Portail::ProConnect::TokenVerifier::InvalidToken)

      Portail::SessionsController::CALLBACKS_PER_MINUTE.times { proconnect_callback }
      expect(response).to redirect_to(auth_failure_path)
      proconnect_callback

      expect(response).to have_http_status(:too_many_requests)
    end
  end

  # Le callback porte un code à usage unique : rendre le refus sur son URL la rendait
  # irrechargeable. Le motif vit en session, la page a sa propre adresse.
  describe "GET /connexion/refusee" do
    it "still explains the refusal when the page is reloaded" do
      mock_proconnect(sub: "sub-unknown")
      proconnect_callback

      get denied_path
      get denied_path

      expect(response).to have_http_status(:forbidden)
      expect(Capybara.string(response.body)).to have_text("Votre compte n'est pas reconnu")
    end

    it "prefills the support mail of a denial with the address, organization, SIRET, reason and reference" do
      travel_to Time.zone.local(2026, 12, 14, 15, 42, 7)
      mock_proconnect(sub: "sub-unknown", email: "agent@exemple.gouv.fr", organization_label: "Mairie de Démo",
        siret: "21750056000016")
      proconnect_callback
      callback_request_id = response.headers["X-Request-Id"]

      follow_redirect!

      expect(response).to have_http_status(:forbidden)
      link = Capybara.string(response.body).find_link("support@hubee.numerique.gouv.fr")
      expect(support_mail(link)).to eq(
        subject: "Connexion refusée au portail HubEE",
        body: <<~BODY.chomp
          Bonjour,

          Je n'arrive pas à me connecter au portail HubEE.

          Contexte (actions effectuées avant le message d'erreur) : [REMPLIR]
          Capture d'écran : [REMPLIR]

          Message affiché : Votre compte n'est pas reconnu
          Motif technique : unknown_agent
          Adresse de connexion : agent@exemple.gouv.fr
          Organisation : Mairie de Démo
          SIRET : 21750056000016
          Date et heure : 14/12/2026 à 15:42:07
          Référence : #{callback_request_id}
        BODY
      )
    end

    # La requête affichée n'est plus celle qui a échoué : mieux vaut aucune référence qu'une fausse.
    it "keeps the denial mail prefilled on reload, without SIRET nor reference" do
      travel_to Time.zone.local(2026, 12, 14, 15, 42, 7)
      mock_proconnect(sub: "sub-unknown", email: "agent@exemple.gouv.fr", organization_label: "Mairie de Démo",
        siret: "21750056000016")
      proconnect_callback
      follow_redirect!
      travel 5.minutes

      get denied_path

      expect(response).to have_http_status(:forbidden)
      body = support_mail(Capybara.string(response.body).find_link("support@hubee.numerique.gouv.fr"))[:body]
      expect(body).to include("Adresse de connexion : agent@exemple.gouv.fr\nOrganisation : Mairie de Démo\n")
      expect(body).to end_with("Date et heure : 14/12/2026 à 15:42:07")
      expect(body).not_to include("SIRET")
      expect(body).not_to include("Référence")
    end

    it "sends the visitor home when no refusal is pending" do
      get denied_path

      expect(response).to redirect_to(root_path)
    end

    # Un motif renommé depuis que l'agent a été refusé : mieux vaut l'accueil qu'une page
    # qui tombe sur une traduction manquante.
    it "sends the visitor home when the reason no longer has a message" do
      mock_proconnect(sub: "sub-unknown")
      proconnect_callback
      ProviderSession.denied.last.update!(denial_reason: "motif_disparu")

      get denied_path

      expect(response).to redirect_to(root_path)
    end

    # Abandonner une tentative doit l'effacer : sans ça, son jeton survivrait un quart
    # d'heure alors que l'agent a explicitement tourné la page.
    it "erases the refused attempt when the agent gives up on it" do
      expect(Portail::ProConnect::Client).to receive(:logout_url)
        .with(hash_including(id_token: "test-id-token"))
        .and_return("https://proconnect.test/session/end?id_token_hint=test-id-token")
      mock_proconnect(sub: "sub-unknown")
      proconnect_callback

      expect { delete "/logout" }.to change(ProviderSession, :count).by(-1)

      expect(response).to relay_to_proconnect("https://proconnect.test/session/end?id_token_hint=test-id-token", heading: "Déconnexion en cours")
    end
  end

  # Deux onglets, une seule session : celui qui agit en second présente le jeton d'avant
  # le renouvellement. La requête doit être refusée sans exposer d'erreur brute.
  describe "a page whose CSRF token has expired" do
    it "reloads the home page instead of failing" do
      agent = create(:agent, provider_sub: "sub-known")
      use_hub_api_fake_client
      sign_in_via_proconnect(agent:)
      ActionController::Base.allow_forgery_protection = true

      delete "/logout", params: {authenticity_token: "périmé"}

      expect(response).to redirect_to(root_path)
      follow_redirect!
      # Session toujours ouverte : la racine renvoie sur les télédossiers, l'alerte survit.
      follow_redirect!
      expect(Capybara.string(response.body)).to have_text("Cette page n'était plus à jour")
    ensure
      ActionController::Base.allow_forgery_protection = false
    end
  end

  # Une page ressortie du cache porterait un jeton CSRF périmé, et le bouton ProConnect
  # échouerait en InvalidAuthenticityToken au clic suivant.
  describe "browser caching" do
    it "forbids storing portal pages" do
      get root_path

      expect(response).to have_http_status(:success)
      expect(response.headers["Cache-Control"]).to eq("no-store")
    end
  end

  describe "GET /connexion/echec" do
    it "renders a comprehensible failure page without a session" do
      get "/connexion/echec"

      expect(response).to have_http_status(:unauthorized)
      expect(response.body).to include("La connexion a échoué")
      # Réessayer ne changera rien à une panne du fournisseur : sans le support, l'agent
      # n'a aucun recours.
      expect(response.body).to include("support@hubee.numerique.gouv.fr")
    end

    it "gives the failure page a mail with the reference of the failed callback" do
      mock_proconnect_transport
      depart_for_proconnect
      get "/connexion/proconnect/retour", params: {error: "access_denied", state: ProConnectTestHelper::STATE}
      callback_request_id = response.headers["X-Request-Id"]

      follow_redirect!

      expect(response).to have_http_status(:unauthorized)
      mail = support_mail(Capybara.string(response.body).find_link("support@hubee.numerique.gouv.fr"))
      expect(mail[:subject]).to eq("Échec de la connexion au portail HubEE")
      expect(mail[:body]).to include("Ma connexion au portail HubEE a échoué.\n")
      expect(mail[:body]).to end_with("Référence : #{callback_request_id}")
      expect(mail[:body]).not_to include("Adresse de connexion")
    end
  end

  # La mise en page, commune à toutes les pages connectées, porte ce qu'on vérifie ici.
  describe "the signed-in portal" do
    # La déconnexion redirige vers ProConnect (cross-origin). Turbo ne sait pas rendre
    # une telle redirection et laisse la page inchangée : la session est bien détruite
    # côté serveur, mais le bouton de connexion ne réapparaît pas. Le formulaire doit
    # donc sortir de Turbo, comme celui de connexion.
    it "renders a logout form that bypasses Turbo" do
      agent = create(:agent, provider_sub: "sub-known")
      use_hub_api_fake_client
      sign_in_via_proconnect(agent:)

      get root_path
      follow_redirect!

      expect(Capybara.string(response.body)).to have_css("form[action='/logout'][data-turbo='false']")
    end

    it "requires a new authentication after too long without activity" do
      agent = create(:agent, provider_sub: "sub-known")
      sign_in_via_proconnect(agent:)

      # follow_redirect! n'est pas décoratif : c'est le seul moyen de vérifier que le
      # message franchit la redirection. Posé en flash.now, il serait perdu ici.
      travel(31.minutes) { get root_path }
      follow_redirect!

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body)).to have_button("S'identifier avec ProConnect")
      # Sans message, l'agent retrouve le bouton de connexion sans savoir pourquoi.
      expect(Capybara.string(response.body)).to have_text("Votre session a expiré")
    end

    # Sans borne absolue, une session entretenue par de l'activité durerait indéfiniment.
    # Les requêtes espacées de moins de 30 minutes empêchent le délai d'inactivité de se
    # déclencher : seule la borne absolue peut fermer celle-ci.
    it "requires a new authentication once the absolute lifetime is reached, even while active" do
      agent = create(:agent, provider_sub: "sub-known")
      opened_at = Time.current
      sign_in_via_proconnect(agent:)

      24.times { |i| travel_to(opened_at + ((i + 1) * 29).minutes) { get root_path } }
      travel_to(opened_at + 12.hours + 1.minute) do
        get root_path
        follow_redirect!
      end

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body)).to have_button("S'identifier avec ProConnect")
    end

    # L'adresse a été corrigée par admin-portal : la session ouverte sous l'ancienne ne tient plus, et la
    # suivante se prend avec la nouvelle (FindAgent refuse l'ancienne).
    it "closes the session on the next request once the agent's address has changed" do
      agent = create(:agent, provider_sub: "sub-known")
      sign_in_via_proconnect(agent:)

      agent.update!(email: "nouvelle.adresse@ville.fr")
      get root_path
      follow_redirect!

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body)).to have_button("S'identifier avec ProConnect")
      expect(Capybara.string(response.body)).to have_text("Votre adresse électronique a changé")
      expect(ProviderSession.count).to eq(0)
    end

    it "keeps the session of an agent whose address is unchanged" do
      agent = create(:agent, provider_sub: "sub-known")
      sign_in_via_proconnect(agent:)

      agent.update!(civility: "ms")
      get root_path

      expect(response).to redirect_to(teledossiers_path)
      expect(ProviderSession.sole).to be_granted
    end

    it "closes access on the next request when the membership is revoked" do
      agent = create(:agent, provider_sub: "sub-known")
      sign_in_via_proconnect(agent:)

      agent.memberships.destroy_all
      get root_path

      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body)).to have_button("S'identifier avec ProConnect")
    end
  end

  describe "DELETE /logout" do
    it "clears the session and departs for the ProConnect end_session URL through the relay page" do
      agent = create(:agent, provider_sub: "sub-known")
      sign_in_via_proconnect(agent:)
      expect(Portail::ProConnect::Client).to receive(:logout_url)
        .with(hash_including(id_token: "test-id-token"))
        .and_return("https://proconnect.test/session/end?id_token_hint=test-id-token")

      delete "/logout"

      expect(response).to relay_to_proconnect("https://proconnect.test/session/end?id_token_hint=test-id-token", heading: "Déconnexion en cours")
    end

    # La session locale est détruite avant tout appel sortant : une panne de ProConnect ne
    # doit jamais retenir un agent connecté au portail.
    it "still signs the agent out of the portal when ProConnect is unreachable" do
      agent = create(:agent, provider_sub: "sub-known")
      sign_in_via_proconnect(agent:)
      expect(Portail::ProConnect::Client).to receive(:logout_url)
        .and_raise(Portail::ProConnect::Client::Unavailable)

      delete "/logout"

      expect(response).to redirect_to(root_path)
      follow_redirect!
      expect(Capybara.string(response.body)).to have_button("S'identifier avec ProConnect")
    end
  end

  # Une panne du fournisseur n'est pas une décision sur l'agent : elle ne doit pas
  # atterrir sur la page de refus, qui parlerait à tort de son compte.
  describe "when ProConnect is unreachable during the callback" do
    it "redirects to the failure page without opening a session" do
      mock_proconnect_transport(email: "a@b.fr")
      expect(Portail::ProConnect::TokenVerifier).to receive(:call)
        .and_raise(Portail::ProConnect::Client::Unavailable)

      proconnect_callback

      expect(response).to redirect_to(auth_failure_path)
    end
  end

  describe "tracing access decisions" do
    it "records a granted access with what it was based on" do
      agent = create(:agent)

      expect { sign_in_via_proconnect(agent:) }.to change(AccessDecision, :count).by(1)

      expect(AccessDecision.last).to have_attributes(outcome: "granted", reason: nil,
        email: agent.email, siret: ProConnectTestHelper::TEST_SIRET, acr: "eidas1-mfa",
        organization_label: "Mairie de Test",
        agent_id: agent.id, membership_id: Membership.last.id)
    end

    # Le scope `idp_id` n'est pas encore demandé — il attend une habilitation ProConnect —
    # mais tout ce qui le consomme est en place : le jour où il arrive, il atterrit en base
    # sans autre changement que la ligne de scope.
    it "records which identity provider the agent came through" do
      sign_in_via_proconnect(agent: create(:agent), idp_id: "idp-dinum")

      expect(AccessDecision.last.idp_id).to eq("idp-dinum")
    end

    # Le chemin le plus long du dispositif : le before_action pose le contexte, Rails.event
    # le transporte, l'abonné le range en colonnes. Aucune spec unitaire ne l'éprouve.
    it "carries the request context all the way to the row" do
      sign_in_via_proconnect(agent: create(:agent))

      expect(AccessDecision.last.ip_address).to be_present
      expect(AccessDecision.last.request_id).to be_present
    end

    # L'abonnement du persisteur est couvert par les compteurs ci-dessus ; celui du
    # journaliseur ne l'est par rien — le retirer ne casserait aucune autre spec.
    it "logs the decision for the CSIRT as well as recording it" do
      # Rails journalise beaucoup pendant une requête : on laisse passer le reste et on
      # n'exige que notre ligne.
      allow(Rails.logger).to receive(:info)
      # Seul l'abonnement est l'objet ici ; les champs complets sont éprouvés dans le spec du
      # logger, et la ligne réellement écrite dans spec/requests/hubee/logging_spec.rb.
      expect(Rails.logger).to receive(:info)
        .with("Décision d'accès", hash_including(event: "Portail::Auth::Decision", outcome: :granted))
        .at_least(:once)

      sign_in_via_proconnect(agent: create(:agent))
    end

    it "records a refusal with its reason" do
      mock_proconnect(sub: "sub-unknown", email: "alex@example.gouv.fr")

      proconnect_callback

      expect(AccessDecision.last).to have_attributes(outcome: "denied",
        reason: "unknown_agent", email: "alex@example.gouv.fr", agent_id: nil)
    end

    # L'agent est connu, aucun rattachement ne correspond : la ligne doit porter son sujet,
    # sinon la population que le pilotage veut compter n'a pas d'identité.
    it "records the agent on a refusal that has one, even without a membership" do
      agent = create(:agent, provider_sub: "sub-known")
      create(:membership, agent:, organization_link: create(:organization_link))
      mock_proconnect(sub: "sub-known", email: agent.email)

      proconnect_callback

      expect(AccessDecision.last).to have_attributes(outcome: "denied",
        reason: "organization_mismatch", agent_id: agent.id, membership_id: nil)
    end

    # Un jeton rejeté est la décision la plus intéressante du lot : quelqu'un a présenté
    # quelque chose qui ne tient pas, et elle n'a aucun sujet.
    it "records a rejected token, which has no subject at all" do
      mock_proconnect_transport(email: "a@b.fr")
      expect(Portail::ProConnect::TokenVerifier).to receive(:call)
        .and_raise(Portail::ProConnect::TokenVerifier::InvalidToken)

      proconnect_callback

      expect(AccessDecision.last).to have_attributes(outcome: "denied", reason: "invalid_token",
        email: nil)
    end

    it "tells a first identity binding from an ordinary sign-in" do
      agent = create(:agent, provider_sub: nil)
      link = OrganizationLink.find_or_create_by!(siret: ProConnectTestHelper::TEST_SIRET, insee_code: "00001")
      create(:membership, agent:, organization_link: link)
      mock_proconnect(sub: "sub-fresh", email: agent.email)

      proconnect_callback

      expect(AccessDecision.last.provider_sub_changed).to be(true)
    end

    it "leaves the flag down when the identity was already bound" do
      sign_in_via_proconnect(agent: create(:agent))

      expect(AccessDecision.last.provider_sub_changed).to be(false)
    end

    # L'invariant du ticket : tracer ne modifie jamais la décision. Rails ne l'applique
    # qu'en production — `raise_on_error` suit `consider_all_requests_local`, pour qu'un
    # abonné cassé se voie en développement. On éprouve donc le réglage de production.
    it "lets a legitimate agent in even when the recorder blows up" do
      Rails.event.raise_on_error = false
      expect(AccessDecision).to receive(:create!).and_raise(ActiveRecord::StatementInvalid)

      sign_in_via_proconnect(agent: create(:agent))

      expect(response).to redirect_to(root_path)
    ensure
      Rails.event.raise_on_error = true
    end
  end

  # Le second facteur est exigé de tout agent, quels que soient son rôle et ses habilitations.
  describe "second factor" do
    memberships = {
      "an entitled member" => {role: "member", data_stream_codes: ["CERTDC"]},
      "an entitled local administrator" => {role: "local_administrator", data_stream_codes: ["CERTDC"]},
      "a local administrator without entitlement" => {role: "local_administrator", data_stream_codes: []}
    }

    def agent_as(role:, data_stream_codes:)
      create(:agent).tap do |agent|
        link = OrganizationLink.find_or_create_by!(siret: ProConnectTestHelper::TEST_SIRET,
          insee_code: ProConnectTestHelper::TEST_INSEE_CODE)
        create(:membership, agent:, organization_link: link, role:, data_stream_codes:)
      end
    end

    memberships.each do |label, attributes|
      context "for #{label}" do
        it "lets the agent in with a second factor" do
          sign_in_via_proconnect(agent: agent_as(**attributes))

          expect(response).to redirect_to(root_path)
          expect(ProviderSession.last).to be_granted
        end

        it "lets the agent in at eidas0-mfa" do
          agent = agent_as(**attributes)

          sign_in_via_proconnect(agent:, acr: "eidas0-mfa", amr: ["mfa"])

          expect(response).to redirect_to(root_path)
          expect(AccessDecision.last).to have_attributes(outcome: "granted", acr: "eidas0-mfa", agent_id: agent.id)
        end

        it "refuses a sign-in without a second factor, without going back to ProConnect" do
          agent = agent_as(**attributes)
          mock_proconnect(sub: agent.provider_sub, email: agent.email, acr: "eidas1", amr: ["pwd"])

          proconnect_callback

          expect(response).to redirect_to(denied_path)
          expect(ProviderSession.last.denial_reason).to eq("second_factor_required")
          expect(AccessDecision.last).to have_attributes(outcome: "denied", reason: "second_factor_required",
            agent_id: agent.id)
          # Le rattachement est trouvé avant le refus : il ne doit pas pour autant passer pour connecté.
          expect(Membership.find_by!(agent:).last_signed_in_at).to be_nil
        end
      end
    end

    # Certains FI imposent leur propre MFA avant que ProConnect ne la demande : l'acr
    # reste eidas1 mais l'amr du jeton vérifié en témoigne.
    it "lets an agent in when the identity provider already imposed MFA" do
      sign_in_via_proconnect(agent: agent_as(role: "member", data_stream_codes: ["CERTDC"]),
        acr: "eidas1", amr: ["pwd", "mfa"])

      expect(response).to redirect_to(root_path)
      expect(ProviderSession.last).to be_granted
    end

    it "explains the refusal as a requirement for every agent" do
      agent = agent_as(role: "member", data_stream_codes: ["CERTDC"])
      mock_proconnect(sub: agent.provider_sub, email: agent.email, acr: "eidas1", amr: ["pwd"])
      proconnect_callback

      get denied_path

      expect(response).to have_http_status(:forbidden)
      page = Capybara.string(response.body)
      expect(page).to have_css("h1", exact_text: "Un second facteur d'authentification est obligatoire")
      expect(page).to have_text("HubEE demande un second facteur d'authentification à tous les agents")
    end

    # Le cas le plus proche d'une connexion : l'agent a un rattachement, seule sa session est refusée.
    it "keeps a refused browser out of the portal pages" do
      agent = agent_as(role: "member", data_stream_codes: ["CERTDC"])
      mock_proconnect(sub: agent.provider_sub, email: agent.email, acr: "eidas1", amr: ["pwd"])
      proconnect_callback

      get teledossiers_path

      expect(response).to redirect_to(root_path)
      follow_redirect!
      expect(response).to have_http_status(:success)
      expect(Capybara.string(response.body)).to have_button("S'identifier avec ProConnect")
    end

    it "departs for ProConnect demanding a second factor, with nothing to suggest" do
      expect(Portail::ProConnect::Client).to receive(:authorization)
        .with(essential_acr: Portail::Access::AuthenticationLevels::SECOND_FACTOR, login_hint: nil, siret_hint: nil)
        .and_return(Portail::ProConnect::Client::Authorization.new(
          url: "https://proconnect.test/api/v2/authorize", state: "s1", nonce: "n1"
        ))

      post proconnect_authorization_path

      expect(response).to relay_to_proconnect("https://proconnect.test/api/v2/authorize", heading: "Connexion avec ProConnect")
    end

    it "escapes the address of ProConnect in the relay page" do
      url = %(https://proconnect.test/api/v2/authorize?state=s1&nonce=n1&x="><script>alert(1)</script>)
      expect(Portail::ProConnect::Client).to receive(:authorization)
        .and_return(Portail::ProConnect::Client::Authorization.new(url:, state: "s1", nonce: "n1"))

      post proconnect_authorization_path

      expect(response).to relay_to_proconnect(url, heading: "Connexion avec ProConnect")
      expect(response.body).not_to include("<script>alert(1)")
    end
  end

  describe "what the logs keep of the ProConnect exchange" do
    # Portée par le corps de la page relais, l'adresse n'est plus celle d'une redirection journalisée.
    it "keeps the address of ProConnect, with the nonce and the agent's address, out of the logs" do
      expect(Portail::ProConnect::Client).to receive(:authorization).and_return(
        Portail::ProConnect::Client::Authorization.new(
          url: "https://proconnect.test/api/v2/authorize?login_hint=agent%40exemple.gouv.fr&nonce=n1&siret_hint=13002526500013&state=s1",
          state: "s1", nonce: "n1"
        )
      )

      events = capture_semantic_logger_events { post proconnect_authorization_path }

      logged = events.map { [it.message, it.payload, it.named_tags].to_s }
      expect(logged).to include(a_string_including("Completed #start"))
      expect(logged).not_to include(a_string_including("proconnect.test"))
    end
  end
end
