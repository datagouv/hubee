# frozen_string_literal: true

module Portail
  class BaseController < ApplicationController
    # Avant l'authentification : un navigateur refusé l'est aussi sur la page de connexion. La page
    # du portail plutôt que le fichier statique de Rails, en anglais et hors DSFR ; les navigateurs
    # refusés, sortis il y a peu, affichent le DSFR.
    allow_browser versions: :modern,
      block: -> { render "portail/errors/unsupported_browser", status: :not_acceptable }

    include Portail::Authentication
    include Portail::Reauthentication
    include Portail::ActivationNotice
    include Pundit::Authorization

    layout "portail"

    # Les pages du portail portent un jeton CSRF lié à la session, et cette session est
    # renouvelée à chaque connexion, refus ou déconnexion. Ressorties du cache par le
    # bouton « précédent », elles présenteraient un jeton périmé — le formulaire
    # ProConnect échouerait en InvalidAuthenticityToken. `no-store` force le navigateur à
    # redemander la page au lieu de la restituer.
    before_action :do_not_cache

    # Un onglet resté ouvert pendant qu'un autre renouvelle la session présente ensuite un
    # jeton périmé — le cas typique étant deux onglets qu'on déconnecte l'un après l'autre.
    # Aucun en-tête n'y peut rien : la page est déjà affichée. La requête reste rejetée,
    # on ne relâche pas la protection ; on remplace seulement l'erreur brute par un
    # rechargement.
    rescue_from ActionController::InvalidAuthenticityToken, with: :reload_stale_page

    # Fermé par défaut : une action qui n'a ni autorisé ni borné explose. Un contrôleur ouvert
    # aux visiteurs s'en exempte par la déclaration qui l'ouvre, ci-dessous. Sur le nom de
    # l'action plutôt que par `only:` : Rails refuse un callback qui cible une action absente, et
    # un contrôleur sans `index` n'aurait pas à s'en défaire lui-même.
    after_action :verify_authorized, unless: :index_action?
    after_action :verify_policy_scoped, if: :index_action?

    # Fermé par défaut : un contrôleur ajouté demain l'est aussi, sauf déclaration ici. Elle
    # vaut pour le contrôleur entier, et lève tout ce qui suppose un agent : un visiteur n'a pas
    # de sujet à autoriser.
    def self.allow_unauthenticated_access
      skip_before_action :require_authentication
      skip_after_action :verify_authorized, :verify_policy_scoped
    end

    # Un refus rend la même 404 qu'une ressource inexistante : distinguer les deux révélerait
    # l'existence de ce que l'agent n'a pas à voir. Seul le journal les sépare.
    rescue_from Pundit::NotAuthorizedError, with: :refuse_access

    # Une règle d'accès qui lit l'amont et n'a pas pu le lire : ni accordé, ni refusé, une panne.
    rescue_from HubAPI::Unavailable, with: :unavailable

    private

    # Un refus d'accès, pour le CSIRT : même canal que l'authentification, qui y joint le
    # contexte de requête.
    def refuse_access
      Rails.event.notify(Access::Refusal.new(reason: :out_of_perimeter, path: request.path,
        agent_id: current_agent.id, membership_id: current_membership.id))
      not_found
    end

    # Garde des contrôleurs réservés à l'administrateur local (abonnements, agents) : un membre est
    # refusé avant toute lecture, base ou amont. Hors Pundit à dessein : un `authorize` ici cocherait
    # `verify_authorized` pour toutes les actions, et un `show` qui oublierait le contrôle de
    # l'enregistrement servi passerait inaperçu. La policy reste l'autorité, rôle compris.
    def require_local_administrator
      refuse_access unless current_membership.local_administrator?
    end

    # En HTML quel que soit le format demandé : une requête Turbo Stream refusée reçoit la page
    # d'erreur, que Turbo affiche à la place de la page. Sans bandeau d'activation : un refus ne fait pas lire l'amont.
    def not_found
      skip_activation_notice
      render("portail/errors/show", locals: {page: :not_found}, status: :not_found, formats: [:html])
    end

    # Un service tiers manque et la page n'a rien à montrer sans lui : une page d'erreur, pas une
    # redirection dont le message s'évapore. Sans bandeau d'activation : l'amont vient de manquer.
    def unavailable
      skip_activation_notice
      render("portail/errors/service_unavailable", status: :service_unavailable, formats: [:html])
    end

    # Le sujet des policies est le rattachement, pas l'agent : le rôle et les habilitations
    # vivent sur lui, et un même agent peut être membre ici et administrateur local ailleurs.
    def pundit_user = current_membership

    def index_action? = action_name == "index"

    def do_not_cache
      response.headers["Cache-Control"] = "no-store"
    end

    def reload_stale_page
      redirect_to root_path, alert: t("portail.errors.stale_page")
    end
  end
end
