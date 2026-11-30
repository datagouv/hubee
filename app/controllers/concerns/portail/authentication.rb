# frozen_string_literal: true

module Portail
  module Authentication
    extend ActiveSupport::Concern

    # Toucher l'enregistrement à chaque requête serait inutilement coûteux : sur une borne
    # de trente minutes, une granularité d'une minute ne change rien.
    TOUCH_THROTTLE = 1.minute

    included do
      helper_method :current_agent, :agent_signed_in?, :current_membership
      before_action :set_event_context
      before_action :resume_session
      before_action :require_authentication
      before_action :enforce_second_factor!
    end

    private

    def require_authentication
      return if agent_signed_in?

      # Un chemin, jamais une URL : sinon redirection arbitraire. GET et HEAD seulement —
      # rejouer un POST après connexion n'aurait pas de sens.
      session[:return_to] = request.fullpath if request.get? || request.head?
      redirect_to root_path
    end

    # Un seul chemin vers ProConnect, pour la connexion comme pour la réauthentification. `state`
    # et `nonce` sont posés ici et relus au retour : ce sont eux qui lient la réponse à notre demande.
    # Rend le `state` de la connexion lancée, nil quand ProConnect ne répond pas.
    def depart_for_proconnect(step_up:, login_hint: nil, siret_hint: nil, unavailable_path: auth_failure_path,
      unavailable_alert: nil)
      authorization = Portail::ProConnect::Client.authorization(step_up:, login_hint:, siret_hint:)
      session[:proconnect_state] = authorization.state
      session[:proconnect_nonce] = authorization.nonce

      redirect_to authorization.url, allow_other_host: true
      authorization.state
    rescue Portail::ProConnect::Client::Unavailable => e
      Rails.logger.error("ProConnect indisponible", e)
      redirect_to unavailable_path, alert: unavailable_alert
      nil
    end

    # À lire avant `adopt_session`, dont le reset_session efface la destination.
    def after_authentication_url
      session.delete(:return_to) || root_path
    end

    # Ce que ce navigateur détient, accordé ou refusé. Un refus laisse lui aussi un
    # enregistrement : il n'ouvre rien, mais il doit pouvoir être relu puis abandonné.
    def find_session_by_cookie
      return @session_in_cookie if defined?(@session_in_cookie)

      # Habilitations chargées d'avance : le garde du second facteur les lit à chaque requête.
      @session_in_cookie = ProviderSession.includes(membership: [:agent, :data_stream_accesses, :organization_link])
        .find_by(id: session[:provider_session_id])
    end

    # `terminate_session` plutôt que `reset_session` : ouvrir une authentification ferme
    # ce que ce navigateur détenait — anti-fixation, et une tentative abandonnée ne
    # survit pas avec son jeton.
    def adopt_session(provider_session)
      terminate_session
      session[:provider_session_id] = provider_session.id
    end

    def terminate_session
      find_session_by_cookie&.destroy
      remove_instance_variable(:@session_in_cookie)
      Current.provider_session = nil
      reset_session
    end

    # Posé une fois par requête : tout événement émis pendant celle-ci le porte, sans qu'aucun
    # point d'émission ne le connaisse. Rails le réinitialise entre deux requêtes.
    def set_event_context
      Rails.event.set_context(ip_address: request.remote_ip, user_agent: request.user_agent,
        request_id: request.request_id)
    end

    # Relu à chaque requête plutôt que porté par le cookie : un rattachement peut devenir
    # à privilèges pendant la session. On éjecte sans élever — détourner une requête
    # quelconque vers ProConnect donnerait un retour qui ne sait plus où renvoyer l'agent.
    # Après `require_authentication` : il n'y a de second facteur à exiger que d'un agent.
    def enforce_second_factor!
      record = Current.provider_session
      return if Portail::Access::SecondFactor.satisfied?(current_membership,
        acr: record.acr, amr: record.amr)

      Rails.event.notify(Portail::Auth::Decision.new(
        outcome: :denied, reason: :second_factor_required,
        email: record.email, acr: record.acr, amr: record.amr,
        agent_id: current_agent.id, membership_id: current_membership.id
      ))

      # `terminate_session` détruit l'enregistrement et réinitialise la session : tout se
      # lit avant, tout se réécrit après.
      email = record.email
      siret = current_membership.organization_link.siret

      terminate_session

      session[:proconnect_step_up] = true
      # Relus par SessionsController#start, pour suggérer l'adresse et l'organisation.
      session[:proconnect_step_up_email] = email
      session[:proconnect_step_up_siret] = siret
      # Vers l'élévation, pas vers un accueil qui ne dirait pas quoi faire.
      redirect_to step_up_path, alert: t("portail.sessions.second_factor_required")
    end

    # Ce que ce navigateur détient devient la session de la requête, si elle tient encore :
    # expirée, ou ouverte avec une adresse qui n'est plus celle de l'agent, elle est fermée ;
    # valide, sa fenêtre d'inactivité glisse.
    def resume_session
      record = find_session_by_cookie
      # Un refus n'est pas une session ouverte : ni la borne d'inactivité ni le message
      # d'expiration ne le concernent.
      return unless record&.granted?

      Current.provider_session = record
      return close_stale_session! if record.expired? || email_superseded?(record)

      record.touch if record.updated_at < TOUCH_THROTTLE.ago
    end

    # L'adresse de l'agent se corrige par l'API interne, session ouverte ou connexion en cours :
    # une connexion qui a résolu l'agent avant le changement ouvre sa session avec l'ancienne.
    # Comparaison exacte : les deux sont écrites depuis Agent#email, déjà normalisée.
    def email_superseded?(record) = record.email != record.membership.agent.email

    # Détruire plutôt qu'oublier le cookie : une session périmée (expirée, ou dont l'adresse
    # n'est plus celle de l'agent) ne doit pas figurer dans un inventaire des sessions
    # ouvertes. L'agent se reconnecte, avec sa nouvelle adresse le cas échéant.
    def close_stale_session!
      terminate_session
      redirect_to root_path, alert: t("portail.sessions.expired")
    end

    # Relu à chaque requête plutôt que porté par le cookie : retirer un rattachement ferme
    # l'accès dès la requête suivante.
    def current_membership = Current.membership

    def current_agent = Current.agent

    def agent_signed_in? = Current.agent.present?
  end
end
