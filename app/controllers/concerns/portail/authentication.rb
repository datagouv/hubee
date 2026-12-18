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
    # Rend le `state` de la connexion lancée, nil quand ProConnect ne répond pas. `departure` : le geste
    # de l'agent, que la page relais lui rappelle (cf. relay_to_proconnect).
    def depart_for_proconnect(essential_acr:, departure:, login_hint: nil, siret_hint: nil,
      unavailable_path: auth_failure_path, unavailable_alert: nil)
      authorization = Portail::ProConnect::Client.authorization(essential_acr:, login_hint:, siret_hint:)
      session[:proconnect_state] = authorization.state
      session[:proconnect_nonce] = authorization.nonce

      relay_to_proconnect(authorization.url, departure:)
      authorization.state
    rescue Portail::ProConnect::Client::Unavailable => e
      Rails.logger.error("ProConnect indisponible", e)
      redirect_to unavailable_path, alert: unavailable_alert
      nil
    end

    # Une page plutôt qu'une redirection : `form-action` vaut pour toute la chaîne de redirections née
    # d'un formulaire, et ProConnect rebondit sans page vers le fournisseur d'identité de l'agent, un
    # domaine qu'on ne peut pas lister. La navigation que lance cette page ne doit rien au formulaire.
    # `departure` (:sign_in, :sign_out ou :reauthentication) : ce que la page dit si l'attente dure.
    def relay_to_proconnect(url, departure:)
      skip_activation_notice
      render "portail/shared/proconnect_relay", locals: {url:, departure:}
    end

    # À lire avant `adopt_session`, dont le reset_session efface la destination.
    def after_authentication_url
      session.delete(:return_to) || root_path
    end

    # Ce que ce navigateur détient, accordé ou refusé. Un refus laisse lui aussi un
    # enregistrement : il n'ouvre rien, mais il doit pouvoir être relu puis abandonné.
    def find_session_by_cookie
      return @session_in_cookie if defined?(@session_in_cookie)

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

    # Ce que ce navigateur détient devient la session de la requête, si elle tient encore :
    # expirée, elle est fermée ; valide, sa fenêtre d'inactivité glisse.
    def resume_session
      record = find_session_by_cookie
      # Un refus n'est pas une session ouverte : ni la borne d'inactivité ni le message
      # d'expiration ne le concernent.
      return unless record&.granted?

      Current.provider_session = record
      return close_expired_session! if record.expired?
      return close_session_of_former_email! if record.email != record.membership.agent.email
      # Comme un rattachement retiré : l'accès se ferme dès la requête suivante, sans autre explication
      # que le refus que l'agent lira en se reconnectant.
      return close_session_of_deactivated_membership! unless record.membership.active?

      record.touch if record.updated_at < TOUCH_THROTTLE.ago
    end

    # Détruire plutôt qu'oublier le cookie : une session expirée ne doit pas figurer dans
    # un inventaire des sessions ouvertes.
    def close_expired_session!
      terminate_session
      redirect_to root_path, alert: t("portail.sessions.expired")
    end

    # L'adresse de l'agent a changé depuis l'ouverture de la session : celle-ci a été accordée à une
    # identité qui n'est plus la sienne. La suivante se prend avec la nouvelle adresse, l'ancienne étant
    # refusée à la connexion.
    def close_session_of_former_email!
      terminate_session
      redirect_to root_path, alert: t("portail.sessions.email_changed")
    end

    def close_session_of_deactivated_membership!
      terminate_session
      redirect_to root_path
    end

    # Relu à chaque requête plutôt que porté par le cookie : retirer un rattachement ferme
    # l'accès dès la requête suivante.
    def current_membership = Current.membership

    def current_agent = Current.agent

    def agent_signed_in? = Current.agent.present?
  end
end
