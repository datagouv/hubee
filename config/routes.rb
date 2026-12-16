Rails.application.routes.draw do
  get "up" => "rails/health#show", :as => :rails_health_check

  mount LetterOpenerWeb::Engine, at: "/letter_opener" if Rails.env.development?

  # Erreurs levées sous /api (cf. config.exceptions_app = routes) : du JSON, jamais une page du portail.
  constraints(->(request) { request.get_header("action_dispatch.original_path")&.match?(%r{\A/api(/|\z)}) }) do
    match "/:status", to: "api/errors#show", via: :all, constraints: {status: /\d{3}/}
  end

  # Pages d'erreur DSFR rendues par l'application (cf. config.exceptions_app = routes). Tout statut
  # d'erreur, pas seulement ceux qu'on connaît : un statut sans route répondrait une page vide.
  match "/:status", to: "portail/errors#show", via: :all, constraints: {status: /[45]\d\d/}

  # La page d'accueil du portail est servie à la racine de l'application.
  root "portail/dashboard#index"

  # Routes explicites plutôt que `resources` : l'inflecteur anglais n'a rien à dire sur un mot
  # français. La redirection de l'agent connecté vit dans le contrôleur d'accueil, pas dans une
  # contrainte de routage qui ne verrait que le cookie et bouclerait sur une session expirée.
  get "teledossiers", to: "portail/deliveries#index", as: :teledossiers
  get "teledossiers/:id", to: "portail/deliveries#show", as: :teledossier
  # Le contenu d'une pièce, du dépôt ou ajoutée ensuite, pas son inventaire : `pieces` n'a ni index
  # ni page propre, la seule réponse de cette adresse est le fichier.
  get "teledossiers/:teledossier_id/pieces/:id", to: "portail/attachments#show", as: :teledossier_piece
  # Toutes les pièces reçues en un zip ; comme pour une pièce, la réponse est le fichier.
  get "teledossiers/:teledossier_id/archive", to: "portail/deliveries/archives#show", as: :teledossier_archive
  # L'état, ressource singulière : un télédossier n'en a qu'un et on le remplace, d'où `update`.
  patch "teledossiers/:teledossier_id/etat", to: "portail/deliveries/states#update", as: :teledossier_etat
  # Les abonnements de l'organisation, réservés à l'administrateur local.
  get "abonnements", to: "portail/subscriptions#index", as: :abonnements
  # Le point admis dans l'identifiant et le format fixé à HTML : un suffixe `.json` reste dans
  # l'identifiant, la gem le refuse, et la réponse est la 404 du portail. Sans le format fixé, Rails
  # le déduirait de l'extension du chemin et chercherait une page d'erreur JSON que le portail n'a pas.
  get "abonnements/:id", to: "portail/subscriptions#show", as: :abonnement, format: false,
    constraints: {id: %r{[^/]+}}, defaults: {format: :html}
  # Les réglages d'un abonnement (réception, mode d'accès) : le formulaire, sans effet de bord, puis
  # l'envoi. Mêmes contraintes d'identifiant que la fiche.
  get "abonnements/:id/modifier", to: "portail/subscriptions#edit", as: :edit_abonnement, format: false,
    constraints: {id: %r{[^/]+}}, defaults: {format: :html}
  patch "abonnements/:id", to: "portail/subscriptions#update", as: nil, format: false,
    constraints: {id: %r{[^/]+}}, defaults: {format: :html}
  # Le départ vers ProConnect du formulaire verrouillé, en POST comme celui de l'ajout d'un agent.
  post "abonnements/:id/modifier/reauthentification", to: "portail/subscriptions/reauthentications#create",
    as: :abonnement_modification_reauthentication, format: false, constraints: {id: %r{[^/]+}}
  # Une consultation des identifiants du client OAuth d'un abonnement API, au clic.
  # Règle : ce qui révèle un secret passe en POST, jamais en GET. Le POST exige le jeton CSRF de la
  # page (une requête forgée ailleurs au nom de l'agent ne lit rien), et il n'est ni préchargé par
  # Turbo au survol, ni mis en cache, ni rejoué depuis l'historique.
  post "abonnements/:abonnement_id/identifiants/consultations",
    to: "portail/subscriptions/credential_consultations#create", as: :abonnement_identifiants_consultations, format: false, constraints: {abonnement_id: %r{[^/]+}}
  # Le retour arrière depuis la page des identifiants redemande cette adresse en GET (Turbo n'en garde
  # pas de copie) : il ramène au bloc des identifiants, qui dit où en est l'agent. Redirection
  # temporaire : un navigateur ne la retient pas. L'identifiant est réencodé : interpolé tel quel, un
  # « ..%2F » décodé en « ../ » mènerait ailleurs sur le site. Pas le helper de route, qui lèverait sur
  # un identifiant contenant « / » : celui-ci mène à un abonnement introuvable, donc à une 404.
  get "abonnements/:abonnement_id/identifiants/consultations",
    to: redirect(status: 302) { |params, _request| "/abonnements/#{ERB::Util.url_encode(params[:abonnement_id])}#identifiants" },
    format: false, constraints: {abonnement_id: %r{[^/]+}}
  # Les agents de l'organisation, un par rattachement, réservés à l'administrateur local.
  get "agents", to: "portail/memberships#index", as: :agents
  # `nouveau` avant `agents/:id`. Le formulaire est sans effet de bord : un GET suffit.
  get "agents/nouveau", to: "portail/memberships#new", as: :new_agent
  # Sans nom : l'adresse est celle de `agents`, qui se distingue par le verbe.
  post "agents", to: "portail/memberships#create", as: nil
  # Le départ vers ProConnect de l'ajout, en POST comme celui des identifiants : le garde de l'action
  # sensible, couvert par le jeton CSRF (un site tiers ne déconnecte pas l'administrateur de ProConnect).
  post "agents/nouveau/reauthentification", to: "portail/memberships/additions/reauthentications#create", as: :new_agent_reauthentication
  # La fiche d'un agent, puis sa modification : la page, et son envoi.
  get "agents/:id", to: "portail/memberships#show", as: :agent
  get "agents/:id/modifier", to: "portail/memberships#edit", as: :edit_agent
  patch "agents/:id", to: "portail/memberships#update", as: nil
  # Son départ vers ProConnect, depuis la fiche, comme celui de l'ajout.
  post "agents/:id/modifier/reauthentification", to: "portail/memberships/modifications/reauthentications#create",
    as: :agent_modification_reauthentication

  # =============================================================================
  # API V2 — GELÉE LE 2026-06-12
  #
  # L'API V2 est dépriorisée au profit du développement du portail V2
  # (repo datagouv/hubee), qui consomme l'API V1 via une gem cliente privée.
  #
  # Ces routes ne doivent PAS être réactivées pour corriger un bug :
  # le gel est intentionnel. La reprise du développement API V2 se fera
  # lorsque nécessaire, dans ce même repo.
  # =============================================================================
  #
  # namespace :api do
  #   namespace :v1 do
  #     resources :organizations, only: %i[index show] do
  #       resources :subscriptions, only: %i[index]
  #     end
  #
  #     resources :data_streams do
  #       resources :subscriptions, only: %i[index create]
  #       resources :data_packages, only: %i[index create]
  #     end
  #
  #     resources :subscriptions, only: %i[show update destroy], param: :id
  #
  #     resources :data_packages, only: %i[index show destroy], param: :id do
  #       resource :transmission, only: %i[create]
  #       resources :subscriptions, only: %i[index], controller: "data_packages/subscriptions"
  #     end
  #   end
  # end

  # API V2 — authentification des systèmes clients (client_credentials). Route
  # dessinée à la main : seule la délivrance de token est exposée, pas le reste
  # de la surface use_doorkeeper (revoke, introspect, token/info, écrans).
  scope "api/oauth", as: "oauth" do
    resource :token, path: "token", only: [:create], controller: "doorkeeper/tokens"
  end

  namespace :api do
    get "ping", to: "pings#show"

    # Filtrage par adresse fait par le reverse proxy, en amont : l'application n'en fait aucun.
    namespace :internal do
      namespace :v1 do
        resources :agents, only: %i[index show create]
        # PATCH seul : une mise à jour partielle. PUT obligerait à renvoyer le prénom et le nom, que ProConnect
        # réécrit, pour les ignorer.
        patch "agents/:id", to: "agents#update", as: nil
      end
    end

    # En dernier sous /api : toute route /api déclarée plus bas serait masquée.
    match "(*path)", to: "errors#not_found", via: :all, format: false
  end

  # Authentification ProConnect
  # En POST : le départ est couvert par le jeton CSRF de Rails.
  post "connexion/proconnect", to: "portail/sessions#start", as: :proconnect_authorization
  # Doit correspondre au redirect_uri déclaré auprès de ProConnect (env + espace
  # partenaires) : les deux se changent ensemble.
  get "connexion/proconnect/retour", to: "portail/sessions#create", as: :proconnect_callback
  get "connexion/echec", to: "portail/sessions#failure", as: :auth_failure
  # Leurs propres adresses, hors du callback : son code à usage unique rendrait ces pages
  # irrechargeables — ProConnect répond 400 sur un code rejoué.
  get "connexion/refusee", to: "portail/sessions#denied", as: :denied
  # Réauthentification d'un agent déjà connecté, avant une action sensible : son départ est le garde de
  # l'action, en POST et couvert par le jeton CSRF (un site tiers ne déconnecte pas l'agent de
  # ProConnect). Une déconnexion ProConnect, puis une connexion qui revient sur
  # `connexion/proconnect/retour`. Ici, le retour de la déconnexion : l'adresse déclarée chez ProConnect
  # (post_logout_redirect_uri) sur chaque environnement, lue à sa seule source.
  get Portail::ProConnect::Client::REAUTHENTICATION_LOGOUT_PATH, to: "portail/reauthentications#start",
    as: :reauthentication_start
  delete "logout", to: "portail/sessions#destroy", as: :logout
end
